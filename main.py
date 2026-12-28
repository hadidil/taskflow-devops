import json
import os
from collections import Counter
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
    app = FastAPI(title="TaskFlow", version=os.getenv("APP_VERSION", "1.0.0"))
    app.mount("/static", StaticFiles(directory=STATIC_DIR), name="static")
    tasks: dict[int, Task] = {}
    next_id = 1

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

    def find_task(task_id: int) -> Task:
        if task_id not in tasks:
            raise HTTPException(status_code=404, detail="Tâche introuvable.")
        return tasks[task_id]

    @app.get("/api/tasks")
    async def list_tasks() -> list[Task]:
        return list(tasks.values())

    @app.post("/api/tasks", status_code=201)
    async def create_task(data: TaskInput) -> Task:
        nonlocal next_id
        task = Task(id=next_id, **data.model_dump())
        tasks[task.id] = task
        next_id += 1
        return task

    @app.put("/api/tasks/{task_id}")
    async def update_task(task_id: int, data: TaskInput) -> Task:
        find_task(task_id)
        task = Task(id=task_id, **data.model_dump())
        tasks[task_id] = task
        return task

    @app.delete("/api/tasks/{task_id}", status_code=204)
    async def delete_task(task_id: int):
        find_task(task_id)
        del tasks[task_id]

    return app


app = create_app()
