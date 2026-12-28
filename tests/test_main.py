import json

import pytest
from fastapi.testclient import TestClient

from main import create_app


@pytest.fixture
def client(monkeypatch):
    monkeypatch.delenv("APP_VERSION", raising=False)
    with TestClient(create_app()) as test_client:
        yield test_client


def test_task_lifecycle(client):
    assert client.get("/api/tasks").json() == []

    response = client.post("/api/tasks", json={"title": "  Préparer le projet  "})
    assert response.status_code == 201
    task = response.json()
    assert task == {"id": 1, "title": "Préparer le projet", "completed": False}
    path = f"/api/tasks/{task['id']}"

    response = client.put(path, json={"title": "Présenter le projet", "completed": True})
    assert response.status_code == 200
    expected = {"id": 1, "title": "Présenter le projet", "completed": True}
    assert response.json() == expected
    assert client.get("/api/tasks").json() == [expected]

    response = client.delete(path)
    assert response.status_code == 204
    assert response.content == b""
    assert client.get("/api/tasks").json() == []
    assert client.post("/api/tasks", json={"title": "Suite"}).json()["id"] == 2


@pytest.mark.parametrize("body", [
    {}, {"title": "  "}, {"title": "a" * 121}, {"title": 42},
    {"title": "Valide", "completed": "true"}, {"title": "Valide", "extra": True},
])
def test_invalid_task(client, body):
    assert client.post("/api/tasks", json=body).status_code == 422
    assert client.get("/api/tasks").json() == []


def test_invalid_update_keeps_existing_task(client):
    task = client.post("/api/tasks", json={"title": "Devoir"}).json()
    assert client.put("/api/tasks/1", json={"title": ""}).status_code == 422
    assert client.get("/api/tasks").json() == [task]


def test_missing_task_and_invalid_id(client):
    assert client.put("/api/tasks/99", json={"title": "Devoir"}).status_code == 404
    assert client.delete("/api/tasks/99").status_code == 404
    assert client.delete("/api/tasks/abc").status_code == 422


def test_probes_and_default_version(client):
    for path, expected in {
        "/health": {"status": "ok"},
        "/ready": {"status": "ready"},
        "/version": {"version": "1.0.0"},
    }.items():
        response = client.get(path)
        assert response.status_code == 200
        assert response.json() == expected


def test_configured_version(monkeypatch):
    monkeypatch.setenv("APP_VERSION", "2.1.0")
    with TestClient(create_app()) as client:
        assert client.get("/version").json() == {"version": "2.1.0"}


def test_ui_assets(client):
    response = client.get("/")
    assert response.status_code == 200
    assert '<html lang="fr">' in response.text
    for path in ["/static/style.css", "/static/app.js"]:
        assert path in response.text
        assert client.get(path).status_code == 200


def test_metrics_and_stdout_logs(client, capsys):
    client.get("/health")
    client.delete("/api/tasks/123")
    client.delete("/api/tasks/456")
    client.get("/unknown")
    response = client.get("/metrics")
    assert response.status_code == 200
    assert response.headers["content-type"].startswith("text/plain")

    lines = response.text.splitlines()
    assert 'taskflow_http_requests_total{route="/api/tasks/{task_id}",status="404"} 2' in lines
    assert 'taskflow_http_errors_total{route="/api/tasks/{task_id}",status="404"} 2' in lines
    assert 'taskflow_http_errors_total{route="unmatched",status="404"} 1' in lines
    assert 'taskflow_http_request_duration_seconds_count{route="/health"} 1' in lines
    assert 'taskflow_http_request_duration_seconds_bucket{route="/health",le="+Inf"} 1' in lines

    entries = [json.loads(line) for line in capsys.readouterr().out.splitlines()]
    assert entries[0]["event"] == "http_request"
    assert entries[1]["method"] == "DELETE"
    assert entries[1]["route"] == "/api/tasks/{task_id}"
    assert entries[1]["status"] == 404
    assert entries[1]["duration_ms"] >= 0


def test_server_error_is_counted():
    app = create_app()

    @app.get("/broken")
    async def broken():
        raise RuntimeError("Test error")

    with TestClient(app, raise_server_exceptions=False) as client:
        assert client.get("/broken").status_code == 500
        assert 'taskflow_http_errors_total{route="/broken",status="500"} 1' in client.get("/metrics").text


def test_replicas_share_persistent_tasks(monkeypatch, tmp_path):
    monkeypatch.setenv("TASKFLOW_DB", str(tmp_path / "tasks.sqlite"))
    with TestClient(create_app()) as first, TestClient(create_app()) as second:
        task = first.post("/api/tasks", json={"title": "Partagée"}).json()
        assert second.get("/api/tasks").json() == [task]
        assert second.delete(f"/api/tasks/{2**63}").status_code == 404
    with TestClient(create_app()) as restarted:
        assert restarted.get("/api/tasks").json() == [task]


def test_readiness_fails_when_storage_is_closed(monkeypatch):
    monkeypatch.delenv("TASKFLOW_DB", raising=False)
    app = create_app()

    @app.post("/close-storage")
    async def close_storage():
        app.state.database.close()

    with TestClient(app) as client:
        assert client.post("/close-storage").status_code == 200
        assert client.get("/health").status_code == 200
        assert client.get("/ready").status_code == 503
