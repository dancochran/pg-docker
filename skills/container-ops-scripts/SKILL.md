---
name: container-ops-scripts
description: >-
  Use this skill when creating, modifying, or testing container utility and
  lifecycle scripts such as backup.sh, restore.sh, entrypoint.sh,
  healthcheck.sh, smoke-test.sh, or Makefile targets.
---

# Container Utility & Operational Scripts Workflow

Follow this workflow when building host-side management scripts (backup, restore, migration, smoke tests) or in-container lifecycle scripts (entrypoints, healthchecks).

## Step 1: Clarify Script Contract & Scope

Before writing a script, define:
1. **Execution context**: Host-side (`docker exec` / `docker compose exec` / `docker run --volumes-from`) vs. in-container (`entrypoint.sh`, `healthcheck.sh`).
2. **Inputs & environment**: Required env vars, CLI flags (`--help`, `--yes`, `--output`, `--dry-run`), and sensible defaults.
3. **Failure modes**: What happens if the container is stopped, disk space is low, the backup file is corrupted, or a restore is interrupted?

Read [ops-script-patterns.md](./references/ops-script-patterns.md) for proven templates and safety patterns.

## Step 2: Implement with Strict Safety Defaults

- Use `#!/usr/bin/env bash` and `set -euo pipefail` (or `#!/bin/sh` + `set -eu` for Alpine/BusyBox in-container scripts).
- Clean up temporary files with `trap cleanup EXIT`.
- **Backups**:
  - Write to a temp file, compress if appropriate, verify non-empty/valid output, write a `.sha256` checksum, and `mv` atomically to the final timestamped filename.
  - Support optional retention pruning (e.g., keep last `N` backups) only *after* the new backup succeeds.
- **Restores**:
  - Verify the backup file exists and passes checksum/format validation *before* stopping services or modifying live state.
  - Require interactive confirmation unless `--yes` is explicitly passed.
  - Never print secrets in command lines (`ps`) or logs.
- **Entrypoints**:
  - Be idempotent across container restarts.
  - End with `exec "$@"` so signals reach the main process as PID 1.

## Step 3: Static Validation

Make the script executable and run syntax/lint checks:

```bash
chmod +x scripts/<script-name>.sh
bash -n scripts/<script-name>.sh
shellcheck scripts/<script-name>.sh 2>/dev/null || true
```

## Step 4: End-to-End Verification (Round-Trip Test)

Never assume a management script works by inspection alone:
- **Backup & Restore**:
  1. Start an ephemeral test container (isolated Compose project name or temporary volume).
  2. Seed known test data (e.g., create a test table/row or sentinel file).
  3. Run `scripts/backup.sh` and verify the artifact + `.sha256` file are created and non-empty.
  4. Destroy/recreate the ephemeral container (or wipe test data in the ephemeral container only).
  5. Run `scripts/restore.sh` against the ephemeral container.
  6. Query/inspect the container and prove the seeded test data matches byte-for-byte.
  7. Tear down the ephemeral test container and remove temporary test artifacts.
- **Smoke Test / Healthcheck**:
  - Run `scripts/smoke-test.sh` against a freshly built image and confirm exit code `0`.

## Step 5: Document Usage

Add concise usage examples for every new utility script to the project's `README.md` (and `Makefile` if present) and list it in Section 6 of [`AGENTS.md`](../../AGENTS.md).
