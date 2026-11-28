# 0001. Record Container Architecture & Operational Decisions

Date: 2026-11-28

## Status

Accepted

## Context

When building and maintaining custom Docker containers and their operational scripts (backup, restore, entrypoint, networking, and security hardening), key decisions—such as why a specific base image was chosen, why a package or UID/GID is required, or how backups are structured—can easily be lost across sessions.

## Decision

We will record significant container design and operational decisions as lightweight Markdown files in `docs/adr/` (e.g., `0002-base-image-selection.md`, `0003-backup-and-restore-strategy.md`) using the standard Context / Decision / Consequences format.

## Consequences

- **Positive**: Future agent sessions and human operators can quickly read `docs/adr/` to understand *why* the container and its scripts are built the way they are before making changes.
- **Negative / Trade-offs**: Requires a brief documentation step when making non-trivial changes to base images, privilege boundaries, or data persistence strategies.
