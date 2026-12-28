# TaskFlow

Projet académique DevOps réalisé par **Hadil Maghnaoui — EMSI**.

TaskFlow permet d’ajouter, d’afficher, de modifier, de terminer et de supprimer des tâches depuis une interface en français. FastAPI sert l’API et les fichiers HTML, CSS et JavaScript. Sur K3s, chaque environnement dispose d’une base SQLite persistante partagée par ses réplicas sur le même nœud. En lancement local, définir `TASKFLOW_DB` vers un fichier pour conserver les tâches après un redémarrage.

## Déploiement et soutenance

| Document | Contenu |
| --- | --- |
| [Guide d’installation](docs/INSTALLATION.md) | Azure, K3s, supervision, intégration GitHub et exploitation |
| [Architecture](docs/ARCHITECTURE.md) | Flux, responsabilités, isolation et choix techniques |
| [Rapport final](docs/RAPPORT_FINAL.md) | Correspondance avec le cahier des charges et résultats observés |
| [Démo de soutenance](DEMO_SOUTENANCE.md) | Écrans, commandes, résultats attendus et questions |

## Démarrage sous Windows (PowerShell)

Prérequis : Python 3.10 ou supérieur.

```powershell
python -m venv .venv
.\.venv\Scripts\python.exe -m pip install -r requirements.txt
.\.venv\Scripts\python.exe -m uvicorn main:app --host 127.0.0.1 --port 8000 --no-access-log
```

Ouvrir [l’interface](http://127.0.0.1:8000/) ou [la documentation interactive de l’API](http://127.0.0.1:8000/docs). Sur macOS et Linux, utiliser `.venv/bin/python` pour les commandes de l’environnement virtuel.

Pour définir la version, exécuter `$env:APP_VERSION = "2.0.0"` avant de lancer le serveur. La valeur par défaut est `1.0.0`.

## API

| Méthode | Route | Résultat |
| --- | --- | --- |
| GET | `/api/tasks` | Liste des tâches (200) |
| POST | `/api/tasks` | Création d’une tâche (201) |
| PUT | `/api/tasks/{task_id}` | Mise à jour d’une tâche (200) |
| DELETE | `/api/tasks/{task_id}` | Suppression sans corps de réponse (204) |
| GET | `/health` | Processus en vie (200) |
| GET | `/ready` | Application prête à recevoir des requêtes (200) |
| GET | `/version` | Version configurée (200) |
| GET | `/metrics` | Métriques au format Prometheus (200) |

POST et PUT acceptent un objet JSON tel que `{"title":"Préparer la présentation","completed":true}`. Le titre est obligatoire et doit contenir de 1 à 120 caractères après suppression des espaces aux extrémités. `completed` est un booléen qui vaut `false` par défaut. PUT remplace ces deux champs. Une tâche introuvable renvoie 404 et une entrée invalide renvoie 422.

## Métriques et journaux

- `taskflow_http_requests_total` compte les requêtes par route et statut.
- `taskflow_http_request_duration_seconds` mesure la latence par route avec un histogramme.
- `taskflow_http_errors_total` compte les réponses HTTP 4xx et 5xx par route et statut.

Chaque requête produit un journal JSON sur la sortie standard avec la méthode, la route, le statut et la durée en millisecondes. L’option `--no-access-log` évite un deuxième journal d’accès généré par Uvicorn.

## Tests

```powershell
.\.venv\Scripts\python.exe -m pip install -r requirements-dev.txt
.\.venv\Scripts\python.exe -m pytest --cov=main --cov-report=term-missing --cov-fail-under=80
```
