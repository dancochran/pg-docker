# 0003. Secret Provisioning and Local Application Connectivity

Date: 2026-11-28

## Status

Accepted

## Context

Both host-based applications/shell scripts and sibling Docker containers need to connect to the local PostgreSQL 18 instance. The admin account (`postgres`) must be provisioned automatically with a complex password, without hardcoding credentials in `Dockerfile`, `compose.yaml`, or git-tracked files, and without exposing secrets in `docker inspect` or `ps` output.

## Decision

1. **Automated Password Generation**: Provide an idempotent host script (`scripts/init-secrets.sh`) that generates a 32-character cryptographically strong, URL-safe password (`secrets/postgres_password`, mode `0600`) when none exists.
2. **Secret Delivery**: Mount `secrets/postgres_password` via Docker Compose `secrets:` at `/run/secrets/postgres_password` and pass `POSTGRES_PASSWORD_FILE=/run/secrets/postgres_password` to PostgreSQL. Enforce `scram-sha-256` authentication.
3. **Local Connectivity**:
   - Bind the host port strictly to loopback (`127.0.0.1:${POSTGRES_PORT:-5432}:5432`) by default so the database is reachable locally without exposing port 5432 on the LAN.
   - Define an explicit, named user-defined bridge network (`pg-local-net`, configurable via `POSTGRES_NETWORK`) so other local Compose stacks can attach and connect to hostname `postgres:5432`.
   - Provide `scripts/psql.sh` and `scripts/connection-info.sh` so shell scripts and local apps can connect without leaking credentials on the command line.

## Consequences

- **Positive**: Zero secrets in git, image layers, `docker inspect`, or process lists; URL-safe passwords work directly in `postgresql://` connection strings without percent-encoding pitfalls.
- **Negative / Trade-offs**: Operators must run `scripts/init-secrets.sh` (or `make init`) once before the first `docker compose up -d`.
