# IMPL.md — Implementation Log & Design Decisions

> Working log of important design decisions, choices, implementation milestones, and status for the local PostgreSQL 18 container project.

---

## 2026-11-28 — Initial Exploration & Planning

### Preflight Findings
- **Workspace**: Clean harness repository containing `AGENTS.md`, `scripts/AGENTS.md`, `config/AGENTS.md`, `.gitignore`, `.dockerignore`, `docs/adr/0001-record-container-decisions.md`, and skills (`container-build-workflow`, `container-ops-scripts`, `skill-creator`).
- **Installed Local Tooling**: `docker` (29.10.1), `hadolint` (2.15.1), `shellcheck`, `dive` (0.13.1), `jq` (1.8.2), `yq` (4.4.5), `make` (4.4.1), `git` (2.56.1).
- **Tooling Gaps / Sandbox Notes**: `trivy` and `syft` are not installed; inside the sandbox, the Docker daemon socket was unreachable and `docker compose` / `buildx` plugins were not detected (to be re-checked on the host when running Docker builds/tests).

### Upstream PostgreSQL 18 Verification
- **Latest PostgreSQL 18 release**: `18.7` (released 2026-11-12). Official tags available for Debian 13 Trixie (`postgres:18.7-trixie`), Debian 12 Bookworm (`postgres:18.7-bookworm`), and Alpine (`postgres:18.7-alpine`).
- **PG 18 Breaking Change — `PGDATA` & `VOLUME`**: Starting with PostgreSQL 18, the official Docker image sets `VOLUME /var/lib/postgresql` with default `PGDATA=/var/lib/postgresql/18/docker` (replacing the legacy `/var/lib/postgresql/data` mount target). All Compose volume definitions and backup/restore assumptions will target `/var/lib/postgresql`.

### Milestones Logged
- Created initial project plan in `PLAN.md` covering 6 milestones (Preflight/ADRs, Image/Compose, Password/Connectivity, Backup/Restore, Smoke/E2E Testing, DX/Docs).

---

## 2026-11-28 — Implementation & End-to-End Verification (Milestones 1–6)

### Architecture & Implementation Decisions
- **ADRs Recorded**:
  - `docs/adr/0002-base-image-and-pg18-storage.md` (`postgres:18.7-trixie`, PG 18 `/var/lib/postgresql` named volume, `gosu` privilege drop).
  - `docs/adr/0003-secrets-and-local-connectivity.md` (`init-secrets.sh` -> `secrets/postgres_password` `0600` -> `POSTGRES_PASSWORD_FILE`, loopback binding `127.0.0.1:5432`, attachable bridge `pg-local-net`).
  - `docs/adr/0004-backup-and-restore-strategy.md` (full-cluster `.tar.gz` containing `globals.sql` + per-DB `pg_dump --format=custom` + `.sha256` + retention pruning).
- **Classic Builder Compatibility**: The host has Docker 29.10.1 + Compose 5.8.0 without the `buildx` plugin, so `COPY --chmod` failed on classic builder. Replaced with `COPY --chown=999:999` + `RUN chmod` in `Dockerfile` so builds succeed with both classic builder and BuildKit.
- **Secret Permissions & Privilege Drop**: Testing caught `/run/secrets/postgres_password: Permission denied` when `Dockerfile` set `USER 999:999` directly, because Docker Compose bind-mounts host `secrets:` preserving host UID (1000) and mode `0600`. Retained the official `postgres` `docker-entrypoint.sh` root-to-`gosu postgres` privilege drop (documented in ADR 0002) and verified in `scripts/smoke-test.sh` that PostgreSQL PID 1 runs as non-root `postgres`.

### Verification Results
- **Static Linting (`make lint`)**: Passed with exit code `0` (`hadolint Dockerfile`, `docker compose -f compose.yaml config --quiet`, `sh -n scripts/healthcheck.sh`, `bash -n scripts/*.sh`, `shellcheck scripts/*.sh`).
- **End-to-End Smoke Test (`./scripts/smoke-test.sh`)**: Passed with exit code `0`:
  - `[1/7]` Idempotent 36-char complex password generation (`0600`).
  - `[2/7]` Built `pg-docker:18.7`, booted healthy, PostgreSQL 18.7 PID 1 running as non-root `postgres`, zero fatal log errors.
  - `[3/7]` Verified loopback TCP reachability (`127.0.0.1`) and sibling-container authentication over user-defined bridge network.
  - `[4/7]` Seeded custom role `smoke_app`, second database `smoke_app_db`, and sentinel rows in both `postgres` and `smoke_app_db`.
  - `[5/7]` Verified atomic backup archive + `.sha256` checksum + `pg_restore --list`.
  - `[6/7]` Destroyed ephemeral volume/container, booted fresh container, ran `scripts/restore.sh --yes`, verified sentinel data and roles match byte-for-byte.
  - `[7/7]` Verified graceful `SIGTERM` shutdown (`exit code 0`) and ephemeral cleanup.

---

## 2026-11-28 — BuildKit Rebuild, Trivy Scan & Syft SBOM

- **Tooling Upgrade**: Verified `docker-buildx` (`0.39.1`), `trivy` (`0.76.2`), and `syft` (`1.57.2`) via `preflight-check.sh`.
- **Dockerfile & Makefile Updates**:
  - Switched `Dockerfile` back to native BuildKit `COPY --chown=999:999 --chmod=...` (removing the extra `RUN chmod` layer).
  - Added `make scan` (`trivy`) and `make sbom` (`syft`) targets to `Makefile` and documented them in `README.md`.
- **BuildKit Rebuild & Smoke Tests**: `make lint` and `./scripts/smoke-test.sh` both passed with exit code `0` using BuildKit (`Image pg-docker:18.7 Built` in 5.0s, zero classic-builder warnings).
- **Trivy Scan (`trivy image --severity HIGH,CRITICAL pg-docker:18.7`)**:
  - Zero secrets detected; zero vulnerabilities introduced by custom layers.
  - Upstream `postgres:18.7-trixie` base image findings:
    - Debian 13.8 OS packages: 75 (`HIGH: 74, CRITICAL: 1` — `libxml2` `CVE-2026-6653`, unfixed upstream).
    - `/usr/local/bin/gosu` (upstream Go binary): 26 (`HIGH: 25, CRITICAL: 1` — Go stdlib `crypto/tls` `CVE-2025-68121`, not exercised by `gosu`).
- **Syft SBOM (`syft pg-docker:18.7`)**:
  - 152 total packages (`148` Debian packages + `4` Go modules), including `postgresql-18`, `postgresql-18-jit`, and `postgresql-client-18` at `18.7-1.pgdg13+5`.

---

## 2026-11-28 — `.gitignore` Refinement for Secret Patterns

- **Issue**: The overly broad `*secret*` glob in `.gitignore` was silently ignoring `scripts/init-secrets.sh` and `docs/adr/0003-secrets-and-local-connectivity.md`, causing `scripts/init-secrets.sh` to be missing when cloning the repo on another machine.
- **Fix**: Replaced `*secret*` with targeted secret-file patterns (`secrets/`, `*.secret`, `*.secrets`, `.secrets`, `*secret*.json`, `*secret*.yaml`, `*secret*.yml`, `*secret*.env`, `*secret*.txt`) while keeping `.example` negations intact. Verified via `git status --ignored` and `git check-ignore` that both files are now unignored while `secrets/postgres_password` and other secret artifacts remain ignored.

