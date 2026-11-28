# 0004. Full-Cluster Logical Backup and Restore Strategy

Date: 2026-11-28

## Status

Accepted

## Context

Because multiple local applications may create their own databases and roles inside this PostgreSQL 18 instance, backing up only the default `postgres` database is insufficient. Backups must be portable across container rebuilds, verified for integrity, written atomically, and restorable safely with explicit confirmation.

## Decision

1. **Backup Format**: `scripts/backup.sh` creates a compressed `.tar.gz` archive containing:
   - `globals.sql` from `pg_dumpall --globals-only` (roles, tablespaces, cluster-level grants).
   - Per-database custom-format dumps (`dbs/<dbname>.dump`) from `pg_dump --format=custom` for every non-template database, each validated with `pg_restore --list`.
   - `databases.list` and `metadata.txt` for deterministic restore ordering and auditability.
2. **Atomicity & Retention**: Backups are staged in a temporary directory inside `backups/`, packed to a temp tarball, verified with `tar -tzf`, atomically renamed to `pg-backup-<UTC-timestamp>.tar.gz`, accompanied by a `.sha256` sidecar file, and only then old backups beyond `BACKUP_KEEP_COUNT` are pruned.
3. **Safe Restore**: `scripts/restore.sh` validates the `.sha256` checksum and tarball structure before prompting for confirmation (bypassable only with `--yes`), restores globals (safely skipping `CREATE ROLE` for the active bootstrap superuser), restores each database via `docker compose exec -T` with `pg_restore`, and runs a post-restore sanity check.

## Consequences

- **Positive**: Captures all local application databases and roles, verifies every dump before finalizing, supports full-cluster or single-database restore, and avoids filesystem-level cold-backup downtime.
- **Negative / Trade-offs**: Logical dumps are slower than physical snapshots for very large multi-hundred-GB databases, which is acceptable for a local development ecosystem.
