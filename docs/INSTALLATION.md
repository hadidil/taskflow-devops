# Installation et exploitation

## Prérequis

Windows PowerShell, Azure CLI connecté à **Azure for Students**, Terraform ≥ 1.6, Docker Desktop en mode Linux, OpenSSH et Git. La souscription doit autoriser `Standard_B4as_v2` en `swedencentral` et les fournisseurs Azure Compute, Network, Storage et DevTestLab. La création initiale de l’état distant exige le droit d’attribuer **Storage Blob Data Contributor** sur le conteneur Terraform.

Exécuter les commandes depuis la racine du dépôt. Si nécessaire, ajouter Azure CLI et Terraform au PATH ou passer leurs chemins absolus avec `-Az` et `-Terraform`.

```powershell
az account set --subscription "Azure for Students"
.\scripts\taskflow.ps1 up
```

Cette commande crée la clé SSH dans `.taskflow/`, initialise le conteneur privé de l’état, exécute Terraform, récupère la clé SSH publique du serveur via Azure et lance Ansible. Elle construit une image de démarrage locale et l’importe dans K3s. Aucun compte GitHub ni registre privé n’est requis pour cet amorçage. Le transfert de l’archive OCI peut prendre plusieurs minutes. Une relance réutilise le stockage d’état, la VM et les paramètres déjà appliqués.

```powershell
$ip = .\scripts\taskflow.ps1 ip
curl.exe --fail --ssl-revoke-best-effort --cacert .taskflow/pki/ca.crt "https://staging.$ip.sslip.io/ready"
curl.exe --fail --ssl-revoke-best-effort --cacert .taskflow/pki/ca.crt "https://prod.$ip.sslip.io/version"
.\scripts\taskflow.ps1 plan
```

L’autorité académique est générée dans `.taskflow/pki`. Utiliser son certificat public `ca.crt` dans curl. L’option Windows `--ssl-revoke-best-effort` conserve la validation du certificat et du nom tout en tolérant l’absence d’un service de révocation pour cette CA académique. Pour les écrans de soutenance, importer cette autorité dans les certificats de confiance du profil de démonstration. Vérifier l’empreinte avant l’import. La clé `ca.key` reste chez l’opérateur.

### Coûts et cycle de vie

L’instance unique utilise un disque Standard SSD de 32 Go, une IP publique statique et un compte Blob Standard LRS distinct. Azure planifie l’arrêt à 23 h UTC. Vérifier le crédit restant dans **Azure for Students → Cost Management**. Le programme ne modifie pas la limite de dépenses. Le disque, l’IP et le stockage peuvent rester facturés lorsque la VM est désallouée.

```powershell
.\scripts\taskflow.ps1 stop
.\scripts\taskflow.ps1 start
# À exécuter après sauvegarde et avec l’autorisation de supprimer les données du projet
.\scripts\taskflow.ps1 recreate
```

`recreate` exécute la destruction puis le provisionnement et la configuration en une commande. `destroy` seul efface le groupe applicatif et le disque. Le conteneur d’état et ses versions restent disponibles. Les tâches et l’historique de supervision se trouvent sur le disque du nœud. Exporter ces données avant la destruction si elles doivent être conservées.

### Exploitation de la supervision

Ouvrir le tunnel décrit dans [DEMO_SOUTENANCE.md](../DEMO_SOUTENANCE.md). Grafana utilise le compte `admin`. Le mot de passe généré se trouve dans `.taskflow/pki/grafana-password`. Garder ce fichier hors de Git et de l’écran partagé. Le tableau **TaskFlow** expose les requêtes, le taux de 5xx, la latence p95, le CPU, la mémoire et l’estimation de disponibilité. L’onglet **Explore** permet d’interroger Loki.

La configuration par défaut livre les notifications SMTP avec STARTTLS à Mailpit, accessible par le tunnel. Pour une boîte externe, copier `monitoring/alertmanager.demo.yml` dans `.taskflow/alertmanager.external.yml` et renseigner le relais, l’expéditeur, le destinataire et, le cas échéant, `auth_username` et `auth_password`. Garder `require_tls: true`. Retirer le `tls_config.ca_file` local si le relais emploie une CA publique. Définir `SMTP_CIDR` et `SMTP_PORT` pour le relais puis relancer `configure`. Pour passer en mode externe après une démo, supprimer le Deployment et le Service Mailpit en monitoring après avoir confirmé la réception sur le relais externe.

### Activer la livraison GitHub

1. Vérifier que **Settings → Environments** contient `dev`, `staging` et `prod`. Le dernier exige l’approbation de la personne désignée. `.\scripts\github-environments.ps1` crée ces paramètres et publie uniquement les URL et certificats publics.
2. Ouvrir l’accès réseau à l’API Kubernetes depuis le runner. Le port 6443 est fermé par défaut. Passer `-ApiRanges @('CIDR_DU_RUNNER')` à `.\scripts\infra.ps1 up`. Un runner GitHub standard utilise des plages dynamiques. Pour une démonstration limitée dans le temps, `-ApiRanges @('0.0.0.0/0')` ouvre le point d’accès TLS et l’authentification OIDC reste obligatoire pour l’API des workloads. Fermer l’accès en relançant `infra.ps1 up` sans `-ApiRanges` après la démonstration. Un runner à IP de sortie fixe permet de limiter ce port à un seul CIDR.
3. Après autorisation de publication, intégrer les commits par PR. Le workflow exécute les contrôles sur les branches de travail et les PR. Le push sur `develop` publie et déploie en `dev`. Le push sur `main` publie et déploie en `staging`. Le job `prod` attend une approbation après le succès de recette.
4. À la première publication, autoriser l’accès en lecture à l’image GHCR pour le cluster. Pour ce dépôt public, rendre le package image public dans **Packages → taskflow-devops → Package settings**. Vérifier la visibilité avant de lancer un déploiement. Si l’image doit rester privée, il faut provisionner un Secret de lecture GHCR dans chaque namespace et configurer les `imagePullSecrets`.
5. Ajouter les contrôles `test` et `docker` à la protection des branches quand GitHub aura enregistré leur première exécution réussie.

GitHub fournit un jeton OIDC de courte durée au job approuvé. Aucune clé SSH ni aucun kubeconfig administrateur n’est stocké côté GitHub. En cas d’échec de la vérification, le script restaure l’image antérieure et rend le job en échec. Pour un retour manuel, utiliser **Actions → TaskFlow CI → Run workflow**, branche `main`, cocher **Restaurer l’image précédente en production** et approuver l’environnement `prod`.
