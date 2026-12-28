# Architecture TaskFlow

```mermaid
flowchart LR
    Git[GitHub develop / main] --> CI[Actions : tests, qualité, SAST, secrets, Trivy]
    CI --> GHCR[GHCR : image versionnée et digest]
    CI --> OIDC[GitHub OIDC]
    OIDC --> API[API K3s et RBAC]
    Admin[Terraform et Ansible] --> Blob[Azure Blob : état et verrou]
    Admin --> VM
    Client[Navigateur] -->|HTTPS 443| Traefik
    subgraph VM[Azure Sweden Central · Standard_B4as_v2 · K3s]
      Traefik -->|HTTPS| Dev[dev]
      Traefik -->|HTTPS| Staging[staging]
      Traefik -->|HTTPS| Prod[prod]
      API --> Dev
      API --> Staging
      API --> Prod
      Dev --> Disk[Volumes local-path distincts · SQLite WAL]
      Staging --> Disk
      Prod --> Disk
      Prom[Prometheus] -->|HTTPS /metrics| Dev
      Prom -->|HTTPS /metrics| Staging
      Prom -->|HTTPS /metrics| Prod
      Prom -->|API K3s : cAdvisor| API
      Alloy[Alloy] -->|API K3s : pods/log| API
      Alloy -->|HTTPS| Loki[Loki]
      Grafana -->|HTTPS| Loki
      Grafana -->|HTTPS| Prom
      Prom -->|HTTPS| AM[Alertmanager]
      AM -->|SMTP STARTTLS| Mail[Mailpit ou relais externe]
    end
    Dev -. lecture .-> GHCR
    Staging -. lecture .-> GHCR
    Prod -. lecture .-> GHCR
```

- **Terraform** réutilise le module réseau et ajoute la VM, l’IP, l’interface et l’arrêt planifié. L’authentification de l’état utilise Entra ID et le verrou repose sur le bail Azure Blob. Le compte d’état survit au cycle de vie du groupe applicatif.
- **Namespaces** séparés avec politique réseau de refus par défaut, admission Pod Security Restricted, identités distinctes et stockage distinct. Traefik parle TLS jusqu’à Uvicorn. Les conteneurs applicatifs s’exécutent sous l’UID 10001 avec système de fichiers racine en lecture seule.
- **Disponibilité** et persistance. Le HPA utilise metrics-server, avec deux réplicas minimum en production. Sur un seul nœud, les pods partagent un volume local par namespace. SQLite en mode WAL permet des lectures concurrentes et des écritures sérialisées sur ce volume. Une panne du nœud affecte les trois environnements. La cible de 99,5 % est un objectif académique et les arrêts de coût affectent cette disponibilité.
- **Livraison**. Le commit SHA identifie le build. Le digest déployé en recette est promu en production après approbation. L’indisponibilité de la nouvelle révision déclenche la restauration du digest précédent. La règle OIDC contrôle l’identité du dépôt, la branche, l’environnement et le chemin des workflows. Son identité est confinée au Deployment TaskFlow de l’environnement désigné.
- **Observabilité**. Prometheus interroge les pods sur HTTPS et cAdvisor via l’API K3s. Alloy lit les journaux des seuls namespaces applicatifs autorisés et les envoie à Loki. Grafana, Prometheus et Alertmanager sont consultables dans le tunnel d’administration. Les cibles académiques sont 99,5 % de disponibilité, p95 sous 300 ms et détection en moins de 5 minutes.

## Références

- [Verrouillage et authentification Azure Blob pour Terraform](https://developer.hashicorp.com/terraform/language/backend/azurerm)
- [Composants K3s](https://docs.k3s.io/installation/packaged-components)
- [Authentification Kubernetes](https://kubernetes.io/docs/reference/access-authn-authz/authentication/)
- [Revue de déploiement GitHub et environnements](https://docs.github.com/en/actions/reference/workflows-and-actions/deployments-and-environments)
- [Source de journaux Kubernetes d’Alloy](https://grafana.com/docs/alloy/latest/reference/components/loki/loki.source.kubernetes/)
