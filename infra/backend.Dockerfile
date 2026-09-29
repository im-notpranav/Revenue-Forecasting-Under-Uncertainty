# Build context: repository root.
FROM python:3.12-slim

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    UV_COMPILE_BYTECODE=1 \
    UV_LINK_MODE=copy \
    UV_PROJECT_ENVIRONMENT=/opt/venv \
    PATH="/opt/venv/bin:$PATH" \
    OMP_NUM_THREADS=1 \
    OPENBLAS_NUM_THREADS=1 \
    MKL_NUM_THREADS=1 \
    NUMEXPR_NUM_THREADS=1

WORKDIR /app/backend
COPY backend/pyproject.toml backend/uv.lock ./

# An optional CA bundle secret lets builds run behind a TLS-intercepting proxy
# (see infra/README.md). It is used only for this step and never stored in the image.
RUN --mount=type=secret,id=ca_bundle \
    if [ -s /run/secrets/ca_bundle ]; then \
      export SSL_CERT_FILE=/run/secrets/ca_bundle PIP_CERT=/run/secrets/ca_bundle; fi; \
    pip install --no-cache-dir "uv>=0.8,<0.9" && \
    uv sync --frozen --no-install-project

COPY backend/ ./

RUN useradd --create-home --uid 1000 pipecast && chown -R pipecast /app
USER pipecast

EXPOSE 8000
CMD ["uvicorn", "app.main:app", "--host", "0.0.0.0", "--port", "8000"]
