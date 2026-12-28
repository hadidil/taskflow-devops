# Rapport final TaskFlow

**Hadil Maghnaoui · EMSI · 28 décembre 2026**

## Objectif et réalisation

TaskFlow est une application FastAPI conteneurisée. Le projet réutilise l’API, l’interface, les tests, le Dockerfile, le module réseau Terraform et le workflow CI du dépôt. Les ajouts portent sur le stockage applicatif partagé, la VM Azure, K3s, la promotion d’images, la supervision et la sécurité.

Une VM `Standard_B4as_v2` en `swedencentral` héberge trois namespaces. Azure Blob conserve l’état Terraform et un bail protège les opérations concurrentes. Ansible configure K3s et applique les ressources. Le workflow construit une image par commit, soumet l’image et les dépendances à Trivy, publie dans GHCR et promeut le digest de recette après approbation en production.

## Matrice de vérification

| Exigence du sujet | Réalisation et preuve |
| --- | --- |
| CI-01 Déclenchement automatique | Workflows `push` et `pull_request` validés localement par actionlint. Exécution GitHub à vérifier après publication autorisée. |
| CI-02 Compilation, tests et couverture | 16 tests réussis sous Windows et dans le conteneur Linux Python 3.12. Couverture de `main.py` de 100 % dans les deux environnements. Rapport XML dans `.taskflow/coverage.xml`. |
| CI-03 Qualité | Ruff et Bandit exécutés. Le workflow publie le rapport de couverture et exige 80 %. |
| CI-04 Image versionnée | Image OCI version `local` construite puis importée dans K3s. Le workflow GHCR utilise le SHA du commit et transmet le digest aux jobs CD. Publication en attente d’autorisation. |
| CD-01 Recette automatique et production approuvée | Les environnements GitHub existent. L’API GitHub confirme `required_reviewers` pour `prod`. Déploiement automatique, authentification OIDC et promotion à vérifier lors d’un run hébergé. |
| CD-02 Retour arrière en moins de cinq minutes | Recette passée de `local` à `demo-rollback`, puis version `local` restaurée et confirmée par HTTPS en 24 s, déploiement de la candidate inclus. |
| IaC-01/02 Réseau, VM, stockage | Terraform a créé 9 ressources applicatives. VM et stockage d’état présents. Le plan suivant affiche `No changes`. |
| IaC-03 Configuration | Ansible installe K3s version `v1.34.7+k3s1` et vérifie l’API. La comparaison Kubernetes ne montre aucun écart sur les namespaces, les trois environnements ni la supervision. L’image OCI a aussi été construite sur la VM avec Buildah pendant la validation, après ralentissement du transfert SSH. |
| IaC-04/05 État distant verrouillé, modules | Le journal Terraform montre l’initialisation du backend Azure et l’acquisition/libération du verrou. Les modules réseau et calcul et le bootstrap Blob sont versionnables. |
| Recréation | `scripts/taskflow.ps1 recreate` enchaîne destruction, provisionnement et configuration. La simulation Terraform vise 9 suppressions et conserve le stockage du backend. Le cycle destructif complet reste à exercer. |
| Cloud | Depuis Windows, les trois interfaces et sondes répondent en HTTPS avec validation X.509 stricte. Cycle CRUD validé en dev, tâche absente des autres environnements. Trois PVC `Bound`. HPA dev passé de 1 à 3 réplicas sous charge CPU. La production avait 2 réplicas disponibles. |
| Monitoring | Prometheus voit les trois namespaces et cAdvisor. Grafana expose six panneaux et confirme ses deux sources. Loki retourne les journaux TaskFlow. Les trois règles passent sous promtool et Alertmanager a livré leurs trois e-mails de test à Mailpit par SMTP avec STARTTLS. Une interruption réelle de collecte en dev a mis `TaskFlowUnavailable` en état `firing` après 93 s. La collecte a ensuite été rétablie. |
| DevSecOps | Gitleaks a analysé les 6 commits atteignables depuis la copie de travail initiale sans fuite détectée. Trivy a terminé le scan des dépendances verrouillées et celui de l’image réellement importée dans K3s, avec zéro résultat critique. L’UID applicatif est 10001. Le test réseau dev vers staging est bloqué. Le RBAC refuse à l’identité de recette l’accès aux Secrets et la modification de prod. K3s confirme le chiffrement AES-CBC des Secrets. |
| Documentation | README, architecture, guide d’installation et script de soutenance dans le dépôt. |

## Budget et sécurité

Azure Resource Manager a retourné `spendingLimit: On` pour Azure for Students. L’arrêt est planifié à 23 h UTC. L’IP publique et le disque peuvent continuer à générer des frais lorsqu’une VM est désallouée. Le projet emploie une CA académique et protège l’API Kubernetes par TLS, des règles réseau et les identités fédérées de GitHub. Le port 6443 reste fermé par défaut dans le NSG.

## Rapports locaux

- `.taskflow/coverage.xml` contient le rapport de couverture machine.
- `.taskflow/ansible-idempotence.log` contient le journal du dernier passage de configuration.
- `.taskflow/trivy-fs.json` contient le scan du fichier de dépendances verrouillées.
- `.taskflow/trivy-azure-image.json` contient le scan de l’image extraite de containerd sur la VM Azure.

## Limites de la validation

- Les objectifs de 99,5 % de disponibilité et de p95 sous 300 ms demandent des mesures sur une période représentative. La VM unique constitue un point de panne commun.
- Mailpit sert de destinataire SMTP de démonstration. La livraison par un fournisseur de messagerie externe exige les paramètres du relais et une adresse de réception autorisée.
- Le code GitHub n’a pas été poussé. La publication GHCR, le premier run complet recette puis production et la revue de ce déploiement doivent être vérifiés après autorisation.
