"""Application settings, validated from environment variables (SPEC §18)."""

from functools import lru_cache
from typing import Literal

from pydantic import Field
from pydantic_settings import BaseSettings, SettingsConfigDict


class Settings(BaseSettings):
    model_config = SettingsConfigDict(env_prefix="PIPECAST_", env_file=".env", extra="ignore")

    environment: Literal["local", "test", "staging", "production"] = "local"
    log_level: str = "INFO"
    log_json: bool = True

    # App role: not a superuser, subject to RLS. Owner role: runs migrations.
    database_url: str = "postgresql+psycopg://pipecast_app:pipecast_app@localhost:5432/pipecast"
    database_owner_url: str = (
        "postgresql+psycopg://pipecast_owner:pipecast_owner@localhost:5432/pipecast"
    )
    redis_url: str = "redis://localhost:6379/0"

    s3_endpoint_url: str = "http://localhost:9000"
    s3_access_key: str = "pipecast"
    s3_secret_key: str = "pipecast-secret"  # noqa: S105 - local default only
    s3_bucket: str = "pipecast"

    jwt_secret: str = Field(default="dev-only-change-me-0123456789abcdef", min_length=32)
    access_token_ttl_seconds: int = 15 * 60
    refresh_token_ttl_days: int = 30
    cookie_secure: bool = False

    encryption_key: str = ""

    google_client_id: str = ""
    google_client_secret: str = ""
    google_redirect_uri: str = "http://localhost:8000/api/v1/auth/google/callback"

    web_base_url: str = "http://localhost:3000"
    cors_origins: list[str] = ["http://localhost:3000"]

    login_rate_limit_per_minute: int = 10

    @property
    def google_oauth_enabled(self) -> bool:
        return bool(self.google_client_id and self.google_client_secret)


@lru_cache
def get_settings() -> Settings:
    return Settings()
