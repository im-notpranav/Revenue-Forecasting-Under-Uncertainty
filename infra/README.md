# Local infrastructure

`make up` runs `docker compose -f infra/docker-compose.yml up -d --build --wait`, starting:

| Service | Port | Notes |
|---|---|---|
| postgres | 5432 | Postgres 16. `postgres/init/01-roles.sh` creates `pipecast_owner` (migrations) and `pipecast_app` (API/workers, subject to RLS) plus the `pipecast` and `pipecast_test` databases |
| redis | 6379 | Celery broker/result backend |
| minio | 9000 (S3), 9001 (console) | `quay.io/minio/minio` — MinIO no longer publishes images on Docker Hub. `minio-init` creates the versioned `pipecast` bucket |
| api | 8000 | FastAPI with `--reload`; `backend/app` is bind-mounted. Docs at http://localhost:8000/api/docs |
| worker, beat | — | Celery, same image as api |
| web | 3000 | `next dev`; `web/` is bind-mounted |

## Building behind a TLS-intercepting proxy (optional)

Normally nothing is needed. If image builds must go through an HTTPS proxy with its own CA (for example the
Claude Code cloud container), create `infra/.env` (git-ignored):

```
DOCKER_BUILD_NETWORK=host              # lets build steps reach a proxy on 127.0.0.1
EXTRA_CA_BUNDLE=/path/to/ca-bundle.crt # passed as a build secret, never stored in images
HTTPS_PROXY=http://127.0.0.1:PORT
https_proxy=http://127.0.0.1:PORT
```
