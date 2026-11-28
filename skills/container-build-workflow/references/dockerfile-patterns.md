# Dockerfile & Compose Patterns

## 1. Base Image Pinning & Reproducibility

- Pin specific version tags (`postgres:16.4-alpine`, `debian:bookworm-slim`, `python:3.12.7-slim-bookworm`) rather than floating tags like `:latest` or `:alpine`.
- For production-critical containers, pin immutable digests (`FROM debian:bookworm-slim@sha256:...`).
- Prefer minimal base images (`-slim`, `-alpine`, or distroless) to reduce image size and CVE surface, while ensuring required runtime debugging or backup tools (e.g., `pg_dump`, `curl`, `ca-certificates`) are intentionally chosen.

## 2. Layer Caching & Hygiene

- Order instructions from least-frequently changed to most-frequently changed:
  1. System packages
  2. Dependency manifests & installs
  3. Configuration files & utility scripts
  4. Application code / assets
- Always combine `apt-get update && apt-get install -y --no-install-recommends ... && rm -rf /var/lib/apt/lists/*` in a single `RUN` layer (or `apk add --no-cache ...` on Alpine).
- Never `COPY . .` without a strict `.dockerignore`. Prefer explicit `COPY` statements.

## 3. Multi-Stage Builds

```dockerfile
# syntax=docker/dockerfile:1.7
FROM golang:1.23-bookworm AS builder
WORKDIR /src
COPY go.mod go.sum ./
RUN go mod download
COPY . .
RUN CGO_ENABLED=0 GOOS=linux go build -o /out/app ./cmd/app

FROM debian:bookworm-slim AS runtime
RUN apt-get update \
    && apt-get install -y --no-install-recommends ca-certificates \
    && rm -rf /var/lib/apt/lists/* \
    && groupadd --gid 10001 app \
    && useradd --uid 10001 --gid app --shell /usr/sbin/nologin --create-home app
COPY --from=builder /out/app /usr/local/bin/app
USER app:app
ENTRYPOINT ["/usr/local/bin/app"]
```

## 4. Non-Root Execution & Volume Permissions

- Create a dedicated user/group with explicit UID/GID (e.g., `10001:10001`) so host bind-mount ownership is predictable.
- Pre-create writable directories (`RUN mkdir -p /data && chown -R app:app /data`) before switching to `USER`.
- If an entrypoint must fix permissions on a mounted volume at startup, drop privileges immediately with `gosu` or `su-exec` before `exec "$@"`, and document why in an ADR.

## 5. Signal Handling (PID 1) & Healthchecks

- Always use JSON-array (`exec`) form: `ENTRYPOINT ["/usr/local/bin/entrypoint.sh"]` and `CMD ["serve"]`.
- Avoid shell form (`CMD my-service`), which wraps the command in `/bin/sh -c` and prevents `SIGTERM` from reaching the child process cleanly.
- Keep `HEALTHCHECK` lightweight, fast, and specific to service readiness:
  ```dockerfile
  HEALTHCHECK --interval=30s --timeout=5s --start-period=15s --retries=3 \
    CMD ["pg_isready", "-U", "postgres"]
  ```

## 6. OCI Metadata Labels

```dockerfile
LABEL org.opencontainers.image.title="my-service" \
      org.opencontainers.image.description="Custom hardened container for my-service" \
      org.opencontainers.image.version="1.0.0" \
      org.opencontainers.image.licenses="MIT"
```

## 7. Compose Best Practices

- Use `compose.yaml` (Compose Specification) without the deprecated top-level `version:` key.
- Define explicit `networks:` and named `volumes:`.
- Use `env_file` or `${VAR:?required}` interpolation so missing required variables fail fast.
- Set `restart: unless-stopped`, `init: true` (when the image lacks a PID 1 reaper), and `logging` rotation (`max-size`, `max-file`) so container logs cannot fill the host disk.
