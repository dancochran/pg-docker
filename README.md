# pg-docker — Local PostgreSQL 18 Container

A hardened, reproducible **PostgreSQL 18.7** container designed for local development ecosystems where host applications, shell scripts, and sibling Docker containers share a local PostgreSQL instance.

## Key Features

- **PostgreSQL 18.7 (Debian 13 Trixie)**: Pinned base image (`postgres:18.7-trixie`), non-root `postgres` execution, `scram-sha-256` authentication, and native PG 18 volume layout (`pgdata:/var/lib/postgresql`, `PGDATA=/var/lib/postgresql/18/docker`).
- **Automatic Complex Password Provisioning**: `scripts/init-secrets.sh` idempotently generates a 36-character, URI-safe complex password into `secrets/postgres_password` (`0600`), mounted into PostgreSQL via `POSTGRES_PASSWORD_FILE` (`/run/secrets/postgres_password`).
- **Local App & Shell Script Connectivity**: Bound to `127.0.0.1:5432` by default for host apps/scripts, plus an explicit attachable Docker bridge network (`pg-local-net`) for sibling containers.
- **Atomic Full-Cluster Backup & Restore**: `scripts/backup.sh` and `scripts/restore.sh` back up cluster roles/globals and all non-template databases in custom format with integrity verification, `.sha256` checksums, retention pruning, and confirmation-gated restores.

---

## Day-to-Day Usage Summary

### 1. Start and Manage the Database
```bash
make up        # Auto-generates secrets/postgres_password (0600) + .env and starts Postgres 18.7
make status    # Check container health
make logs      # Follow PostgreSQL logs
make down      # Stop container (preserves your pgdata volume)
```

### 2. Connect from Shell Scripts, Host Apps & Containers
```bash
make psql                                                        # Interactive psql session (no host psql required)
./scripts/psql.sh -c "SELECT version();"                         # Non-interactive query
make conn                                                        # Redacted connection summary
DATABASE_URL="$(./scripts/connection-info.sh --show-uri)" ./app  # Pass URI to a local host app
eval "$(./scripts/connection-info.sh --export)"                  # Export PG* vars & DATABASE_URL in a shell script
```
Sibling local Docker containers can attach to the external bridge network `pg-local-net` and connect to `postgres:5432`.

### 3. Back Up and Restore
```bash
make backup                                                                    # Atomic full-cluster .tar.gz + .sha256 in ./backups/
make restore FILE=backups/pg-backup-<timestamp>.tar.gz                         # Validates checksum & prompts before restoring
./scripts/restore.sh --database my_app_db backups/pg-backup-<timestamp>.tar.gz # Single-database restore
```

### 4. Lint, Scan, and Test Changes
```bash
make lint      # hadolint, docker compose config, bash -n, shellcheck
make scan      # Trivy HIGH/CRITICAL CVE scan
make sbom      # Syft package inventory
make test      # Full isolated end-to-end smoke + backup/restore round-trip test
```

---

## Local Prerequisites & Tooling

When cloning this repository onto a new machine, install the following tools before building and running the container.

### Required (Build, Run, Connect, Backup/Restore)
- **Docker Engine** and **Docker Compose v2** (`docker compose`)
- **Docker Buildx plugin** (`docker-buildx-plugin` / BuildKit) — required for `COPY --chmod` in [Dockerfile](Dockerfile)
- **Standard Unix utilities**: `bash` (4.0+), `make`, `tar`, `gzip`, `sha256sum`, and `openssl` (falls back to `/dev/urandom` if absent)
  - *Note: host `psql` is **not** required — `./scripts/psql.sh` executes `psql` inside the container.*

### Recommended (Linting, Security Scanning & Inspection)
- **`hadolint`** — Dockerfile linter (`make lint`)
- **`shellcheck`** — Shell script static analyzer (`make lint`)
- **`trivy`** — Image vulnerability & secret scanner (`make scan`)
- **`syft`** — SBOM / package catalog generator (`make sbom`)
- **`dive`** *(optional)* — Interactive image layer explorer

### Verify a New Machine
Run the included preflight script to check which tools and Docker plugins are installed:
```bash
./skills/container-build-workflow/scripts/preflight-check.sh
```

> **Machine-local files**: `.env`, `secrets/postgres_password`, and `backups/` are intentionally excluded by `.gitignore`. Running `make init` (or `make up`) on a fresh clone automatically generates a new complex password and `.env` for that machine.

---

## Quick Start

```bash
# 1. Generate complex admin password (secrets/postgres_password) and .env
make init

# 2. Build and start PostgreSQL 18
make build
make up

# 3. Verify container health and connection info
make status
make conn
```

---

## Connecting Local Applications & Shell Scripts

### Interactive or Scripted `psql` (No Host `psql` Required)
```bash
# Interactive session
./scripts/psql.sh

# Single query or piped SQL in shell scripts
./scripts/psql.sh -c "SELECT version();"
echo "SELECT datname FROM pg_database WHERE datistemplate = false;" | ./scripts/psql.sh -At
```

### Local Host Applications (URI / Environment Variables)
```bash
# View redacted connection summary
./scripts/connection-info.sh

# Pass DATABASE_URL to a local app launcher
DATABASE_URL="$(./scripts/connection-info.sh --show-uri)" ./my-local-app

# Export PGHOST, PGPORT, PGUSER, PGDATABASE, PGPASSWORD, DATABASE_URL in a shell script
eval "$(./scripts/connection-info.sh --export)"
```

### Sibling Docker Containers
Attach other local Compose services to the external network `pg-local-net` and connect to `postgres:5432`:
```yaml
networks:
  pg-local-net:
    external: true
```

---

## Backup & Restore

### Create a Full-Cluster Backup
```bash
# Writes backups/pg-backup-<UTC-timestamp>.tar.gz + .sha256 sidecar
make backup
# or directly with custom retention:
./scripts/backup.sh --keep 14
```

### Restore a Backup
```bash
# Interactive confirmation prompt (verifies .sha256 and archive integrity first)
make restore FILE=backups/pg-backup-20261128T140000Z.tar.gz

# Restore a single database only
./scripts/restore.sh --database my_app_db backups/pg-backup-20261128T140000Z.tar.gz

# Non-interactive restore (automation/CI)
./scripts/restore.sh --yes backups/pg-backup-20261128T140000Z.tar.gz
```

---

## Linting & End-to-End Verification

```bash
# Static checks (hadolint, docker compose config, bash -n, shellcheck)
make lint

# Security scan (Trivy) and SBOM inspection (Syft)
make scan
make sbom

# Full ephemeral end-to-end smoke test (password gen, healthcheck, TCP & network
# connectivity, backup -> fresh container -> restore round-trip, graceful SIGTERM)
make test
```

---

## Architecture Decisions & Tracking

- Project plan & milestones: [PLAN.md](PLAN.md)
- Implementation log: [IMPL.md](IMPL.md)
- Architecture Decision Records: [docs/adr/](docs/adr/)
