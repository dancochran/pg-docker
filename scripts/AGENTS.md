# Container Utility & Lifecycle Scripts Rules (`scripts/`)

These rules apply specifically when working inside `scripts/` (e.g., `backup.sh`, `restore.sh`, `entrypoint.sh`, `healthcheck.sh`, `smoke-test.sh`, `migrate.sh`):

1. **Activate `container-ops-scripts`**: Follow [`skills/container-ops-scripts/SKILL.md`](../skills/container-ops-scripts/SKILL.md) when creating or modifying container utility scripts.
2. **Strict Mode & Portability**:
   - Start Bash scripts with `#!/usr/bin/env bash` and `set -euo pipefail` (or `#!/bin/sh` with `set -eu` if running inside minimal Alpine/BusyBox containers without Bash).
   - Validate all scripts with `bash -n` (or `sh -n`) and `shellcheck` if installed.
   - Make all scripts executable (`chmod +x`) and include a `--help` / usage message for host-side management scripts.
3. **Backup & Restore Integrity**:
   - Write backups to a temporary file first, verify non-zero/valid output, generate a checksum (`.sha256`), and atomically rename to the final timestamped filename.
   - Restore scripts must verify checksums/archive integrity before mutating live data and require explicit confirmation (or an explicit `--yes` flag) when overwriting existing state.
4. **No Secret Leakage**:
   - Never pass secrets directly on the command line where they appear in `ps` output (prefer env vars like `PGPASSWORD`, `.pgpass`, `MYSQL_PWD`, or mounted secret files).
   - Never print secret values in error messages or debug logs (`set -x` must never be enabled around secrets).
5. **Signal Handling in Entrypoints**:
   - Container entrypoint scripts must finish with `exec "$@"` so the main application runs as PID 1 and receives `SIGTERM` cleanly.
