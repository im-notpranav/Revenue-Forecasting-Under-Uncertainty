# syntax=docker/dockerfile:1.7
# Build context: repository root. Dev image (next dev); production runs on Vercel (SPEC §18).
FROM node:22-alpine

ENV NEXT_TELEMETRY_DISABLED=1
WORKDIR /app/web

RUN --mount=type=secret,id=ca_bundle \
    if [ -s /run/secrets/ca_bundle ]; then export NODE_EXTRA_CA_CERTS=/run/secrets/ca_bundle; fi; \
    npm install -g pnpm@10.33.0

COPY web/package.json web/pnpm-lock.yaml ./
RUN --mount=type=secret,id=ca_bundle \
    if [ -s /run/secrets/ca_bundle ]; then export NODE_EXTRA_CA_CERTS=/run/secrets/ca_bundle; fi; \
    pnpm install --frozen-lockfile

COPY web/ ./

EXPOSE 3000
CMD ["pnpm", "dev", "--hostname", "0.0.0.0", "--port", "3000"]
