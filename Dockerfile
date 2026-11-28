# syntax=docker/dockerfile:1

FROM postgres:18.7-trixie

LABEL org.opencontainers.image.title="pg-docker" \
      org.opencontainers.image.description="Hardened local PostgreSQL 18.7 container with automated secret provisioning and backup/restore tooling" \
      org.opencontainers.image.version="18.7.0" \
      org.opencontainers.image.source="https://github.com/local/pg-docker" \
      org.opencontainers.image.licenses="MIT"

COPY --chown=999:999 --chmod=0644 config/postgresql.conf /etc/postgresql/postgresql.conf
COPY --chown=999:999 --chmod=0755 scripts/healthcheck.sh /usr/local/bin/healthcheck.sh

# Official postgres docker-entrypoint.sh starts as root solely to read host-owned
# 0600 /run/secrets/postgres_password and initialize volume ownership, then drops
# privileges via gosu so PostgreSQL (PID 1) runs as non-root user postgres (ADR 0002).
HEALTHCHECK --interval=10s --timeout=5s --start-period=15s --retries=5 \
  CMD ["/usr/local/bin/healthcheck.sh"]

CMD ["postgres", "-c", "config_file=/etc/postgresql/postgresql.conf"]
