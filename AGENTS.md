# AGENTS.md — Docker Container Development Harness

This project is a postgres container for running locally as part of a larger application ecosystem. It should use the latest version 18 postgres available. 

Other local applications will need to connect to the postgres instance in the container, both shell scripts and actual applications. The creation of the container should allow for automatic creation of a complex password for the default pg admin account and setting it in postgres. The database should configure storage that can be easily backed up and restored using utility shell scripts. 

As we work on the application, create and maintain a working plan with status in the local file PLAN.md.

As we implement the application, create and maintain a working log of important design decisions, choices, implementation milestones and status in the local file IMPL.md.

Refer to these local files to keep your working memory fresh as we collaborate on the application.

This repository uses a structured **AI Agent Harness** tailored for designing, building, hardening, testing, and operating **Docker containers** and their accompanying management scripts (e.g., backup/restore, entrypoints, healthchecks, and smoke tests).

All agents operating in this workspace MUST follow the guidelines below.

---

## 1. Core Operating Principles

1. **Explore First, Act Second**: Inspect existing `Dockerfile`, `compose.yaml`, `scripts/`, `config/`, and local Docker context before proposing or making changes. Never guess base image tags, package names, or CLI flags when you can verify them.
2. **Build, Harden, and Verify Incrementally**:
   - Design minimal, reproducible images with pinned base versions, non-root execution, and explicit `HEALTHCHECK` definitions.
   - Lint (`hadolint`, `shellcheck`, `docker compose config`) before building; build and run smoke tests before declaring a container ready.
3. **Zero Secret Leakage**:
   - Never hardcode passwords, API keys, TLS private keys, or tokens in `Dockerfile` (`ENV`/`ARG`), `compose.yaml`, or scripts.
   - Never copy `.env` or secret files into an image build context (keep `.dockerignore` strict).
   - Use Docker secrets, mounted secret files, or runtime environment variables documented in `.env.example`.
4. **Data & Blast-Radius Safety**:
   - Never destroy persistent volumes (`docker compose down -v`, `docker volume rm`, `docker system prune --volumes`) or overwrite live data via restore scripts without explicit human confirmation.
   - Verify the active Docker context (`docker context show`) before running mutating commands.
5. **Test Utility Scripts End-to-End**:
   - Operational scripts (such as database `backup.sh` and `restore.sh`) must be tested in a full round-trip against an ephemeral container (seed data -> backup -> fresh container -> restore -> verify data).

---

## 2. Repository & Harness Layout

```text
.
├── AGENTS.md                        # Root instructions (Antigravity, OpenCode, Codex, Cursor)
├── CLAUDE.md -> AGENTS.md           # Symlink so Claude Code loads the exact same rules
├── README.md                        # Human & agent onboarding guide
├── .gitignore                       # Ignores secrets, local backups, volume data, agent scratch
├── .dockerignore                    # Keeps harness files, .git, secrets, and backups out of images
├── bootstrap.sh                     # Optional script to inject this harness into a target directory
├── .agents/                         # Antigravity customization root
│   ├── skills -> ../skills          # Symlink for native skill discovery
│   ├── hooks.json                   # Lifecycle hooks (PreToolUse docker safety gate)
│   ├── mcp_config.json.example      # Template MCP server integrations
│   └── scripts/
│       └── docker-safety-gate.sh    # Deterministic shell guardrail for Docker & host commands
├── .claude/                         # Claude Code & OpenCode customization root
│   ├── skills -> ../skills          # Symlink for Claude Code / OpenCode skill discovery
│   └── settings.json                # Claude Code PreToolUse hook wiring
├── skills/                          # Canonical on-demand agent skills & runbooks
│   ├── container-build-workflow/    # Runbook: design, lint, build, scan, and smoke-test containers
│   ├── container-ops-scripts/       # Runbook: write & verify backup/restore, entrypoint, and ops scripts
│   └── skill-creator/               # Meta-skill: scaffold project-specific skills
├── scripts/
│   └── AGENTS.md                    # Scoped rules for utility & lifecycle scripts (backup, restore, entrypoint)
├── config/
│   └── AGENTS.md                    # Scoped rules for container configs, compose files, and .env.example
└── docs/
    └── adr/                         # Architecture Decision Records (base images, storage, security)
```

---

## 3. Container Build Standards

- **Base Images**: Pin explicit semantic version tags (and preferably immutable `@sha256:...` digests for production). Never use `:latest`.
- **Minimal Attack Surface**: Use multi-stage builds to exclude build toolchains from final runtime images. Clean package manager caches in the same `RUN` layer.
- **Non-Root by Default**: Create and switch to a dedicated non-root `USER` (with fixed UID/GID where volume permissions matter) unless root is strictly required and documented in an ADR.
- **Signals & Health**:
  - Use JSON-array `ENTRYPOINT` / `CMD` (`exec` form) so the main process receives `SIGTERM` cleanly as PID 1 (or use an init wrapper like `tini` / `--init`).
  - Define a lightweight, meaningful `HEALTHCHECK` in the `Dockerfile` or `compose.yaml`.
- **OCI Metadata**: Include standard `org.opencontainers.image.*` `LABEL`s (title, description, source, version).

---

## 4. Utility Scripts & Operations Standards

- **Strict Shell Mode**: Every Bash script must start with `#!/usr/bin/env bash` and `set -euo pipefail`, and pass `bash -n` and `shellcheck` (if installed).
- **Backup & Restore Safety**:
  - Backups must write atomically (temp file -> verify non-empty/valid -> checksum -> move into place) and support configurable retention or timestamped filenames.
  - Restores must validate the backup artifact before touching live data and require explicit confirmation (or `--yes` flag) before overwriting an existing database or volume.
- **Idempotency**: Entrypoint, initialization, and setup scripts must be safe to re-run on container restarts without corrupting existing state.

---

## 5. Progressive Context & Skills

To keep context focused, detailed procedures live in [`skills/`](./skills/) and directory-specific `AGENTS.md` files:
- Activate **`container-build-workflow`** when creating or updating a `Dockerfile`, `compose.yaml`, `.dockerignore`, or building, scanning, and smoke-testing images.
- Activate **`container-ops-scripts`** when writing or testing management scripts such as `backup.sh`, `restore.sh`, `entrypoint.sh`, `healthcheck.sh`, or `Makefile` targets.
- Activate **`skill-creator`** when codifying a container-specific runbook (e.g., upgrades, migrations, or troubleshooting) into a reusable skill.

---

## 6. Project-Specific Context (Fill In Per Container)

- **Container / Service Name**: `postgres` (`pg-docker:18.7`)
- **Base Image**: `postgres:18.7-trixie`
- **Exposed Ports**: `127.0.0.1:${POSTGRES_PORT:-5432}:5432/tcp`
- **Persistent Volumes**: `pgdata:/var/lib/postgresql` (PG 18 `PGDATA=/var/lib/postgresql/18/docker`)
- **Secrets**: `secrets/postgres_password` mounted at `/run/secrets/postgres_password` (`POSTGRES_PASSWORD_FILE`)
- **Network**: `pg-local-net` (configurable via `POSTGRES_NETWORK`, explicit user-defined bridge)
- **Utility Scripts**: `scripts/init-secrets.sh`, `scripts/psql.sh`, `scripts/connection-info.sh`, `scripts/backup.sh`, `scripts/restore.sh`, `scripts/smoke-test.sh`, `scripts/healthcheck.sh`
- **Standard Commands**: `make init`, `make lint`, `make build`, `make up`, `make down`, `make psql`, `make backup`, `make restore`, `make test`
