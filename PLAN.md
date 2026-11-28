# PLAN.md — Local PostgreSQL 18 Container

> Working plan and milestone tracker for the local PostgreSQL 18 container ecosystem.
> Status legend: `[ ]` Pending · `[~]` In Progress · `[x]` Complete · `[!]` Blocked

---

## 1. Goal & Requirements

Build a hardened, reproducible **PostgreSQL 18** Docker container for local development as part of a larger application ecosystem:

1. **PostgreSQL 18 (Latest Minor)**: Pinned to `postgres:18.7-trixie` using PG 18's `/var/lib/postgresql` volume layout and `PGDATA=/var/lib/postgresql/18/docker`.
2. **Local Application & Shell Script Connectivity**:
   - Accessible from host applications and shell scripts over localhost TCP (`127.0.0.1:${POSTGRES_PORT:-5432}:5432`).
   - Accessible from sibling local Docker containers via an explicit, attachable user-defined bridge network (`pg-local-net`).
   - Clean connection helpers (`scripts/psql.sh`, `scripts/connection-info.sh`) with zero secret leakage in git, image layers, or `ps`.
3. **Automatic Complex Admin Password Generation**:
   - Idempotent host script (`scripts/init-secrets.sh`) generates a 36-character, URI-safe complex password in `secrets/postgres_password` (`0600`), mounted via `POSTGRES_PASSWORD_FILE` (`/run/secrets/postgres_password`).
4. **Backup & Restore Storage and Utility Scripts**:
   - Persistent named volume `pgdata:/var/lib/postgresql`.
   - Atomic, checksummed full-cluster `scripts/backup.sh` and validated, confirmation-gated `scripts/restore.sh`, verified end-to-end with a round-trip smoke test.

---

## 2. Design Decisions (Confirmed)

| # | Decision | Adopted Choice | Status |
|---|----------|----------------|--------|
| D1 | **Base image variant** | `postgres:18.7-trixie` (Debian 13) | Accepted (ADR 0002) |
| D2 | **Persistent storage** | Named Docker volume (`pgdata:/var/lib/postgresql`) | Accepted (ADR 0002) |
| D3 | **Backup scope & format** | Full cluster (`globals.sql` + per-DB `pg_dump --format=custom` in `.tar.gz` + `.sha256`) | Accepted (ADR 0004) |
| D4 | **Password provisioning** | Host-side `scripts/init-secrets.sh` -> `secrets/postgres_password` (`0600`) -> `POSTGRES_PASSWORD_FILE` | Accepted (ADR 0003) |
| D5 | **Docker Compose tooling** | Docker Compose v5.8.0 confirmed; classic builder compatibility handled in `Dockerfile` | Verified |

---

## 3. Milestones

### Milestone 1: Preflight, Architecture Decisions & Project Scaffolding
**Status:** `[x]` Complete

- [x] Inspect workspace layout, harness rules (`AGENTS.md`, `scripts/AGENTS.md`, `config/AGENTS.md`), and local tooling (`hadolint`, `shellcheck`, `make`, `docker`).
- [x] Verify latest PostgreSQL 18 release (`18.7`) and PG 18 `PGDATA` / volume mount breaking change (`/var/lib/postgresql`).
- [x] Review milestones and confirm Design Decisions (D1–D5) with user.
- [x] Verify host Docker daemon & `docker compose` availability.
- [x] Record ADRs in `docs/adr/` (`0002`, `0003`, `0004`).
- [x] Update `.gitignore` and `.dockerignore` (`secrets/`, `PLAN.md`, `IMPL.md`, `Makefile`, `*.md`).
- [x] Populate Section 6 of `AGENTS.md` with project-specific context.

---

### Milestone 2: Container Image, Configuration & Compose Stack
**Status:** `[x]` Complete

- [x] Author `Dockerfile` pinned to `postgres:18.7-trixie` with OCI labels, `/usr/local/bin/healthcheck.sh`, custom `postgresql.conf`, and `gosu` non-root privilege drop (ADR 0002).
- [x] Author `config/postgresql.conf` with local-dev defaults (`scram-sha-256`, memory tuning, UTC stderr logging).
- [x] Author `.env.example` documenting all configurable parameters.
- [x] Author `compose.yaml` (`POSTGRES_PASSWORD_FILE` secret mount, `pgdata:/var/lib/postgresql`, `127.0.0.1:${POSTGRES_PORT:-5432}:5432`, `pg-local-net` bridge network, `restart: unless-stopped`, `healthcheck`, JSON log rotation).
- [x] Pass static validation: `hadolint Dockerfile` and `docker compose config --quiet`.

---

### Milestone 3: Automated Password Provisioning & Local Connectivity
**Status:** `[x]` Complete

- [x] Implement `scripts/init-secrets.sh` (idempotent 36-char URI-safe complex password, `0600` permissions, `.env` bootstrap).
- [x] Implement `scripts/psql.sh` (TTY-aware `psql` wrapper reading secret inside container).
- [x] Implement `scripts/connection-info.sh` (redacted summary by default; `--show-uri`, `--export`, `--pgpass` on demand).
- [x] Validate all scripts with `bash -n`, `sh -n`, and `shellcheck`.

---

### Milestone 4: Backup & Restore Utility Scripts
**Status:** `[x]` Complete

- [x] Implement `scripts/backup.sh` (atomic temp-dir staging, `pg_dumpall --globals-only`, per-DB `pg_dump --format=custom`, `pg_restore --list` verification, `.tar.gz` + `.sha256`, retention pruning).
- [x] Implement `scripts/restore.sh` (pre-restore `.sha256` + archive validation, interactive confirmation + `--yes`, single-DB `--database` support, safe bootstrap-role filtering, post-restore sanity check).
- [x] Validate all scripts with `bash -n` and `shellcheck`.

---

### Milestone 5: Build, Smoke Tests & End-to-End Verification
**Status:** `[x]` Complete

- [x] Build `pg-docker:18.7` image and inspect metadata.
- [x] Implement and run `scripts/smoke-test.sh` against an isolated ephemeral Compose project:
  1. Idempotent `0600` password generation.
  2. Healthy boot, non-root `postgres` PID 1, zero fatal log errors.
  3. Host loopback TCP (`127.0.0.1`) & sibling-container bridge network connectivity.
  4. Multi-DB + custom role seeding and atomic backup + `.sha256` verification.
  5. Fresh container recreation and `restore.sh --yes` byte-for-byte verification.
  6. Graceful `SIGTERM` shutdown (`exit code 0`) and ephemeral cleanup.

---

### Milestone 6: Developer Experience & Documentation
**Status:** `[x]` Complete

- [x] Create `Makefile` with standard targets (`init`, `lint`, `build`, `up`, `down`, `restart`, `status`, `logs`, `psql`, `conn`, `backup`, `restore`, `test`).
- [x] Create `README.md` with quickstart, connecting local apps & shell scripts, backup/restore usage, and testing instructions.
- [x] Finalize `PLAN.md`, `IMPL.md`, and `AGENTS.md` Section 6.
