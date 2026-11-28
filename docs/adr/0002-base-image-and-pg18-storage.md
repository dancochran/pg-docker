# 0002. Base Image Selection and PostgreSQL 18 Storage Layout

Date: 2026-11-28

## Status

Accepted

## Context

This container provides a local PostgreSQL 18 instance shared by multiple host applications, shell scripts, and sibling Docker containers. We need a pinned, reproducible base image with reliable locale/collation behavior and PostgreSQL 18-compliant persistent storage.

Starting with PostgreSQL 18, the official Docker image changed its `VOLUME` target from `/var/lib/postgresql/data` to `/var/lib/postgresql` with a version-scoped `PGDATA` path (`/var/lib/postgresql/18/docker`).

## Decision

1. **Base Image**: Pin to `postgres:18.7-trixie` (Debian 13) rather than `postgres:18.7-alpine` or floating `:18` / `:latest` tags.
   - Debian (`glibc`) provides standard collation behavior and straightforward compatibility with common PostgreSQL extensions compared to Alpine (`musl`).
2. **Privilege Drop & Non-Root Runtime**: Retain the official `postgres` image's `docker-entrypoint.sh` startup flow, which starts as `root` solely to read the host-owned `0600` secret file (`/run/secrets/postgres_password`) and ensure `/var/lib/postgresql` ownership, then immediately drops privileges via `exec gosu postgres` so the PostgreSQL server (PID 1 and all backend workers) runs strictly as non-root `postgres` (UID/GID `999:999`). Because Docker Compose bind-mounts host `secrets:` preserving host UID/mode (`0600`), starting directly as UID 999 would fail with `Permission denied` unless secret permissions were weakened or host `chown` were required.
3. **Storage Layout**: Mount the named volume `pgdata` at `/var/lib/postgresql` (never `/var/lib/postgresql/data`), honoring PostgreSQL 18's default `PGDATA=/var/lib/postgresql/18/docker`.

## Consequences

- **Positive**: Predictable collations, strong compatibility with local apps and extensions, zero root execution inside the container, and native alignment with PostgreSQL 18's volume layout.
- **Negative / Trade-offs**: Slightly larger image footprint (~440 MB vs ~280 MB for Alpine). If a user later switches from a named volume to a host bind mount, host directory ownership must match UID/GID `999:999`.
