from typing import Literal

from fastapi import APIRouter, Response, status
from pydantic import BaseModel

from app.core.db import check_database
from app.core.redis import check_redis

router = APIRouter(tags=["health"])


class HealthChecks(BaseModel):
    database: bool
    redis: bool


class HealthResponse(BaseModel):
    status: Literal["ok", "degraded"]
    version: str
    checks: HealthChecks


@router.get("/health", response_model=HealthResponse)
def health(response: Response) -> HealthResponse:
    checks = HealthChecks(database=check_database(), redis=check_redis())
    ok = checks.database and checks.redis
    if not ok:
        response.status_code = status.HTTP_503_SERVICE_UNAVAILABLE
    return HealthResponse(status="ok" if ok else "degraded", version="0.1.0", checks=checks)
