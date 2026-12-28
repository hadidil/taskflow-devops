# TaskFlow

Projet académique DevOps réalisé par **Hadil Maghnaoui — EMSI**.

TaskFlow permet d’ajouter, d’afficher, de modifier, de terminer et de supprimer des tâches depuis une interface en français. FastAPI sert l’API et les fichiers HTML, CSS et JavaScript. Les tâches sont conservées en mémoire dans un seul processus et sont perdues au redémarrage.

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
