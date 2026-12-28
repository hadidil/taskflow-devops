# Démonstration de soutenance

Durée proposée de 10 à 12 minutes. Les résultats ci-dessous sont les résultats attendus pendant la démonstration. Les résultats obtenus lors de la préparation figurent dans le [rapport final](docs/RAPPORT_FINAL.md).

## Préparation

Ouvrir PowerShell dans le dépôt et garder un deuxième terminal pour le tunnel. Si la VM est désallouée, la démarrer. Importer uniquement `.taskflow/pki/ca.crt` dans le profil de navigateur dédié. Garder la clé SSH, la clé de CA, le mot de passe Grafana et les sorties contenant des jetons hors du partage d’écran.

```powershell
.\scripts\taskflow.ps1 start
$ip = .\scripts\taskflow.ps1 ip
$ca = ".taskflow/pki/ca.crt"
$sshArgs = @('-o', 'BatchMode=yes', '-o', 'StrictHostKeyChecking=yes', '-o',
    "UserKnownHostsFile=$($pwd.Path)/.taskflow/known_hosts", '-i', '.taskflow/operator')
```

## 1. Dépôt, CI et approbation

**Écrans** GitHub → **Code**, **Pull requests**, **Actions → TaskFlow CI**, **Packages → taskflow-devops**, **Settings → Environments → prod**. Dans Actions, ouvrir un run réussi de `main`, le job de staging et l’artefact `coverage-report`. Cette partie nécessite la publication autorisée des workflows et au moins un run GitHub.

```powershell
git log --oneline --decorate -12
.\.venv\Scripts\python.exe -m pytest -p no:cacheprovider --cov=main --cov-report=term-missing --cov-fail-under=80
gh api repos/hadidil/taskflow-devops/branches/main --jq '{name,protected}'
gh api repos/hadidil/taskflow-devops/environments/prod --jq '.protection_rules[].type'
```

**Attendu** Tests réussis, couverture au-dessus de 80 %, branche protégée et règle `required_reviewers`. Le job `prod` attend la revue après le succès de staging et utilise le même digest GHCR.

**À expliquer** La CI contrôle le code, le programme compilé, les commits et l’image. Le digest lie le binaire testé en recette au binaire promu en production.

## 2. Infrastructure Azure et état Terraform

**Écrans** Portail Azure → **taskflow-rg** → VM, NSG et arrêt automatique. Ouvrir ensuite **taskflow-state-rg → Containers → tfstate**. Afficher les métadonnées du blob et l’historique des versions sans ouvrir le contenu de l’état.

```powershell
.\scripts\taskflow.ps1 plan
az vm show -g taskflow-rg -n taskflow-k3s --query "{size:hardwareProfile.vmSize,region:location}" -o table
ssh @sshArgs "azureuser@$ip" 'sudo k3s secrets-encrypt status'
```

**Attendu** Plan sans changement à paramètres identiques, `Standard_B4as_v2`, `swedencentral` et chiffrement des Secrets activé.

**À expliquer** Terraform provisionne. Azure Blob conserve l’état et bloque deux applications concurrentes. Ansible configure le serveur et rend les ressources Kubernetes.

## 3. K3s, HTTPS et isolation

**Écrans** Navigateur sur `https://dev.<IP>.sslip.io`, `https://staging.<IP>.sslip.io` et `https://prod.<IP>.sslip.io`. Ouvrir les informations du certificat et ajouter une tâche dans `dev`.

```powershell
foreach ($ns in @('dev','staging','prod')) {
    curl.exe --fail --ssl-revoke-best-effort --cacert $ca "https://$ns.$ip.sslip.io/ready"
    ssh @sshArgs "azureuser@$ip" "sudo k3s kubectl -n $ns get deploy,pod,svc,ingress,hpa,pvc,networkpolicy"
}
ssh @sshArgs "azureuser@$ip" 'sudo k3s kubectl top pods -A'
ssh @sshArgs "azureuser@$ip" 'sudo k3s kubectl auth can-i patch deployment/taskflow -n staging --as=github-taskflow:staging'
ssh @sshArgs "azureuser@$ip" 'sudo k3s kubectl auth can-i patch deployment/taskflow -n prod --as=github-taskflow:staging'
ssh @sshArgs "azureuser@$ip" 'sudo k3s kubectl auth can-i get secrets -n staging --as=github-taskflow:staging'
Get-Content scripts/verify-hpa.sh -Raw |
    ssh @sshArgs "azureuser@$ip" 'sudo bash -s'
```

**Attendu** `{"status":"ready"}` dans chaque environnement. Les métriques HPA apparaissent après les premières collectes. Le test CPU de 80 secondes augmente le nombre de réplicas dev. Les trois contrôles RBAC renvoient `yes`, `no`, `no`. La tâche ajoutée en dev reste dans dev.

**À expliquer** Les sondes pilotent le trafic et les redémarrages. Le HPA décide du nombre de pods à partir de l’utilisation CPU. Chaque namespace a son volume, ses règles réseau et son identité de livraison.

## 4. Grafana, Loki et notifications

Dans un second PowerShell, redéfinir les variables de préparation puis laisser le tunnel tourner.

```powershell
Get-Content scripts/observe.sh -Raw |
    ssh @sshArgs -o ExitOnForwardFailure=yes -L 3000:127.0.0.1:3000 -L 9090:127.0.0.1:9090 -L 9093:127.0.0.1:9093 -L 3100:127.0.0.1:3100 -L 8025:127.0.0.1:8025 "azureuser@$ip" 'sudo bash -s'
```

**Écrans** Grafana sur `https://localhost:3000` → **Dashboards → TaskFlow**. Dans **Explore**, choisir Loki et exécuter `{namespace="staging"} |= "http_request"`. Ouvrir également `https://localhost:9090/targets`, `https://localhost:9093` et la boîte de démonstration `https://localhost:8025`.

Dans le premier terminal, générer du trafic et vérifier les règles et la livraison.

```powershell
1..20 | ForEach-Object { curl.exe -fsS --ssl-revoke-best-effort --cacert $ca "https://staging.$ip.sslip.io/api/tasks" }
docker run --rm --mount "type=bind,source=$($pwd.Path)/monitoring,target=/monitoring,readonly" -w /monitoring --entrypoint /bin/promtool prom/prometheus:v3.5.3 test rules rules.test.yml
Get-Content scripts/verify-monitoring.sh -Raw |
    ssh @sshArgs "azureuser@$ip" 'sudo bash -s'
```

**Attendu** Trois règles testées par promtool. Trois messages SMTP de test identifiables par leur nom dans Mailpit. Les requêtes Prometheus et Loki sont confirmées par le script.

**À expliquer** Prometheus détecte les écarts, Alertmanager groupe et distribue les notifications et Mailpit montre les e-mails effectivement reçus. Les séries synthétiques vérifient les seuils. La seconde commande injecte des notifications dans Alertmanager pour exercer la livraison SMTP.

Pour mesurer le délai de détection en direct dans dev, garder l’onglet **Alerts** de Prometheus ouvert pendant le test suivant. Il restaure la collecte à la fin.

```powershell
Get-Content scripts/verify-alert-live.sh -Raw |
    ssh @sshArgs "azureuser@$ip" 'sudo bash -s'
```

## 5. Retour arrière chronométré

**Écrans** Terminal et GitHub Actions. Exécuter la démonstration native en staging. Pour le rollback GitHub, ouvrir **Actions → TaskFlow CI → Run workflow**, choisir `main` et cocher l’option de rollback après au moins deux versions déployées en production. Valider la revue demandée.

```powershell
Get-Content scripts/verify-rollback.sh -Raw |
    ssh @sshArgs "azureuser@$ip" "sudo bash -s -- $ip"
```

**Attendu** La version devient `demo-rollback`, puis la version précédente réapparaît en moins de 300 secondes et le service répond en HTTPS.

**À expliquer** Kubernetes restaure le template précédent. Le pipeline conserve aussi le digest antérieur, vérifie que les réplicas sont disponibles et contrôle la version servie.

## Questions probables du professeur

| Question | Réponse courte |
| --- | --- |
| Pourquoi une seule VM ? | Le quota régional est adapté à une seule instance de 4 vCPU, et sa désallocation limite le coût étudiant. |
| Quelle différence entre Terraform et Ansible ? | Terraform gère les ressources Azure et leur état. Ansible configure Ubuntu, installe K3s et applique les manifestes. |
| Comment l’état est-il verrouillé ? | Le backend Azure acquiert un bail exclusif sur le blob durant les opérations qui nécessitent le verrou. |
| Les trois environnements sont-ils isolés ? | Les pods, réseaux, permissions, certificats et volumes sont séparés par namespace. La VM et le plan de contrôle sont partagés. |
| Pourquoi SQLite avec plusieurs replicas ? | Le mode WAL permet à des processus sur le même nœud de partager le fichier local. Une évolution multi-nœud demanderait une base externe. |
| Liveness et readiness servent à quoi ? | Liveness vérifie que le processus vit. Readiness vérifie que le stockage est lisible et que le pod peut recevoir du trafic. |
| Comment l’HPA réagit-il ? | Kubernetes compare l’utilisation CPU aux requêtes CPU des pods et ajuste les réplicas dans les limites déclarées. |
| Où sont les secrets ? | Les clés d’opérateur restent locales, les Secrets Kubernetes sont chiffrés au repos et GitHub obtient un jeton OIDC éphémère. |
| Peut-on certifier 99,5 % de disponibilité aujourd’hui ? | Il s’agit de la cible du sujet. Une période d’observation est nécessaire pour mesurer la disponibilité et inclut les arrêts de la VM. |
| Comment avez-vous testé les trois alertes ? | Test des expressions et temporisations par promtool, puis test de livraison des trois noms via Alertmanager et SMTP. |
| Comment prouver que le rollback est rapide ? | Mesurer le temps entre la révision candidate et la vérification HTTPS de la version restaurée. |
| Que se passe-t-il si Trivy trouve une CVE critique ? | Le job renvoie le code 1 et le job de publication reste bloqué. |
