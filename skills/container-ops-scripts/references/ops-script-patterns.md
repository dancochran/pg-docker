# Container Operational Script Patterns

## 1. Standard Host-Side Script Skeleton

```bash
#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

usage() {
  cat <<EOF
Usage: $(basename "$0") [OPTIONS]

Description of what this management script does.

Options:
  -h, --help    Show this help message
EOF
}

TMP_DIR=""
cleanup() {
  [[ -n "${TMP_DIR}" && -d "${TMP_DIR}" ]] && rm -rf "${TMP_DIR}"
}
trap cleanup EXIT
```

## 2. Atomic Backup Pattern

1. Create a timestamped target name in UTC: `TIMESTAMP="$(date -u +%Y%m%dT%H%M%SZ)"`.
2. Stream output to a temporary file inside the destination directory (same filesystem so `mv` is atomic):
   - e.g., `${BACKUP_DIR}/.tmp-${SERVICE}-${TIMESTAMP}.sql.gz`
3. Verify the temp file is non-empty (`[[ -s "$tmp_file" ]]`) and passes archive integrity (`gzip -t "$tmp_file"` or `pg_restore --list "$tmp_file"`).
4. Atomically rename to the final path (`mv "$tmp_file" "$final_file"`).
5. Write a sidecar checksum (`sha256sum "$(basename "$final_file")" > "${final_file}.sha256"`).
6. Only *after* steps 1–5 succeed, optionally prune backups older than `RETENTION_DAYS` or beyond `KEEP_COUNT`.

## 3. Safe Restore Pattern

1. Require an explicit backup file path argument.
2. Verify the file exists, is readable, and passes `.sha256` verification if a sidecar checksum exists.
3. Require explicit confirmation before mutating live state:
   ```bash
   if [[ "${AUTO_YES}" != true ]]; then
     read -r -p "This will overwrite data in '${CONTAINER_NAME}'. Continue? [y/N] " reply
     [[ "${reply}" =~ ^[Yy]$ ]] || { echo "Aborted."; exit 1; }
   fi
   ```
4. For databases, prefer consistent logical or physical restore commands (`pg_restore --clean --if-exists`, `mysql`, `mongorestore`, etc.) executed via `docker compose exec -T` (disable TTY allocation with `-T` so piped stdin/stdout is never corrupted).
5. Run a post-restore sanity check (e.g., table count or healthcheck) before reporting success.

## 4. Database-Specific Tips

- **PostgreSQL**: Prefer `pg_dump --format=custom` (`.dump`, natively compressed and verifiable via `pg_restore --list`) or `pg_dumpall` when roles/globals are needed. Use `-T` with `docker compose exec -T db pg_dump ...`.
- **MySQL / MariaDB**: Use `mysqldump --single-transaction --routines --triggers --quick` to avoid locking InnoDB tables. Pass credentials via `MYSQL_PWD` env var inside the container, never `-p<password>` on the CLI.
- **SQLite**: Never `cp` a live SQLite database file while writes may occur; use `sqlite3 /data/app.db ".backup '/tmp/backup.db'"` or `VACUUM INTO`.
- **Volume Tarball Backups**: For generic file volumes (Redis RDB, uploads, configs), stop the writer or flush state first (`redis-cli BGSAVE`), then run a read-only helper container mounting the volume `:ro` to stream `tar -czf -`.

## 5. Entrypoint Signal Handling Pattern

```sh
#!/bin/sh
set -eu

# 1. Idempotent initialization (only when needed)
if [ ! -f /data/.initialized ]; then
  echo "Initializing data directory..."
  touch /data/.initialized
fi

# 2. Hand off PID 1 to the main process so SIGTERM works cleanly
exec "$@"
```

## 6. Recommended `Makefile` Entrypoints

When a container project grows beyond a couple of scripts, expose standard `Makefile` targets so both humans and agents have predictable commands:
- `make lint` — `hadolint`, `shellcheck`, `docker compose config --quiet`
- `make build` — `docker compose build`
- `make up` / `make down` — start/stop local stack (never `-v` in `down`)
- `make test` — `./scripts/smoke-test.sh`
- `make backup` — `./scripts/backup.sh`
- `make logs` — `docker compose logs -f --tail=100`
