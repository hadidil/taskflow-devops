import json
import os
import sqlite3
from collections import Counter
from contextlib import asynccontextmanager, closing
from pathlib import Path
from time import perf_counter
from typing import Annotated

from fastapi import FastAPI, HTTPException, Request, Response
from fastapi.responses import FileResponse
from fastapi.staticfiles import StaticFiles
from pydantic import BaseModel, ConfigDict, StringConstraints


STATIC_DIR = Path(__file__).resolve().parent / "static"
LATENCY_BUCKETS = (0.005, 0.01, 0.025, 0.05, 0.1, 0.25, 0.5, 1, 2.5, 5, 10)
Title = Annotated[str, StringConstraints(strip_whitespace=True, min_length=1, max_length=120)]


class TaskInput(BaseModel):
    model_config = ConfigDict(extra="forbid", strict=True)

    title: Title
    completed: bool = False


class Task(TaskInput):
    id: int


def create_app() -> FastAPI:
    database_path = os.getenv("TASKFLOW_DB", ":memory:")
    schema = """
        CREATE TABLE IF NOT EXISTS tasks (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            title TEXT NOT NULL,
            completed INTEGER NOT NULL
        )
    """

    @asynccontextmanager
    async def lifespan(app: FastAPI):
        with closing(sqlite3.connect(database_path, timeout=5)) as database:
            database.row_factory = sqlite3.Row
            if database_path != ":memory:":
                database.execute("PRAGMA journal_mode = WAL")
            with database:
                database.execute(schema)
            app.state.database = database
            yield

    app = FastAPI(
        title="TaskFlow", version=os.getenv("APP_VERSION", "1.0.0"), lifespan=lifespan,
    )
    app.mount("/static", StaticFiles(directory=STATIC_DIR), name="static")

    requests: Counter[tuple[str, int]] = Counter()
    latency_count: Counter[str] = Counter()
    latency_sum: Counter[str] = Counter()
    latency_buckets: Counter[tuple[str, float]] = Counter()

    @app.middleware("http")
    async def observe_request(request: Request, call_next):
        start = perf_counter()
        status = 500
        try:
            response = await call_next(request)
            status = response.status_code
            return response
        finally:
            route = getattr(request.scope.get("route"), "path", "unmatched")
            duration = perf_counter() - start
            requests[route, status] += 1
            latency_count[route] += 1
            latency_sum[route] += duration
            for bucket in LATENCY_BUCKETS:
                if duration <= bucket:
                    latency_buckets[route, bucket] += 1
            print(json.dumps({
                "event": "http_request",
                "method": request.method,
                "route": route,
                "status": status,
                "duration_ms": round(duration * 1000, 3),
            }), flush=True)

    @app.get("/", include_in_schema=False)
    async def index():
        return FileResponse(STATIC_DIR / "index.html")

    @app.get("/health")
    async def health():
        return {"status": "ok"}

    @app.get("/ready")
    async def ready():
        try:
            app.state.database.execute("SELECT id FROM tasks LIMIT 1").fetchone()
        except sqlite3.Error as exc:
            raise HTTPException(status_code=503, detail="Stockage indisponible.") from exc
        return {"status": "ready"}

    @app.get("/version")
    async def version():
        return {"version": app.version}

    @app.get("/metrics")
    async def metrics():
        request_lines = ["# TYPE taskflow_http_requests_total counter"]
        error_lines = ["# TYPE taskflow_http_errors_total counter"]
        metric = "taskflow_http_request_duration_seconds"
        latency_lines = [f"# TYPE {metric} histogram"]

        for (route, status), count in requests.items():
            labels = f'route={json.dumps(route)},status="{status}"'
            request_lines.append(f"taskflow_http_requests_total{{{labels}}} {count}")
            if status >= 400:
                error_lines.append(f"taskflow_http_errors_total{{{labels}}} {count}")

        for route, count in latency_count.items():
            label = f"route={json.dumps(route)}"
            for bucket in LATENCY_BUCKETS:
                value = latency_buckets[route, bucket]
                latency_lines.append(f'{metric}_bucket{{{label},le="{bucket}"}} {value}')
            latency_lines.append(f'{metric}_bucket{{{label},le="+Inf"}} {count}')
            latency_lines.append(f"{metric}_count{{{label}}} {count}")
            latency_lines.append(f"{metric}_sum{{{label}}} {latency_sum[route]}")

        output = "\n".join(request_lines + error_lines + latency_lines) + "\n"
        return Response(output, media_type="text/plain; version=0.0.4")

    def task_from_row(row: sqlite3.Row) -> Task:
        return Task(id=row["id"], title=row["title"], completed=bool(row["completed"]))

    def require_task(cursor: sqlite3.Cursor) -> None:
        if cursor.rowcount == 0:
            raise HTTPException(status_code=404, detail="Tâche introuvable.")

    def sqlite_id(task_id: int) -> int:
        # Values outside SQLite's INTEGER range cannot match an existing task.
        return task_id if 0 < task_id <= 2**63 - 1 else 0

    @app.get("/api/tasks")
    async def list_tasks() -> list[Task]:
        rows = app.state.database.execute("SELECT * FROM tasks ORDER BY id").fetchall()
        return [task_from_row(row) for row in rows]

    @app.post("/api/tasks", status_code=201)
    async def create_task(data: TaskInput) -> Task:
        with app.state.database as database:
            cursor = database.execute(
                "INSERT INTO tasks (title, completed) VALUES (?, ?)", (data.title, data.completed),
            )
            return Task(id=cursor.lastrowid, **data.model_dump())

    @app.put("/api/tasks/{task_id}")
    async def update_task(task_id: int, data: TaskInput) -> Task:
        with app.state.database as database:
            require_task(database.execute(
                "UPDATE tasks SET title = ?, completed = ? WHERE id = ?",
                (data.title, data.completed, sqlite_id(task_id)),
            ))
        return Task(id=task_id, **data.model_dump())

    @app.delete("/api/tasks/{task_id}", status_code=204)
    async def delete_task(task_id: int):
        with app.state.database as database:
            require_task(database.execute("DELETE FROM tasks WHERE id = ?", (sqlite_id(task_id),)))

    return app


app = create_app()
