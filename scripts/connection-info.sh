#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

if [[ -f "${PROJECT_ROOT}/.env" ]]; then
  set -a
  # shellcheck disable=SC1091
  source "${PROJECT_ROOT}/.env"
  set +a
fi

DB_HOST="${POSTGRES_BIND_ADDR:-127.0.0.1}"
DB_PORT="${POSTGRES_PORT:-5432}"
DB_USER="${POSTGRES_USER:-postgres}"
DB_NAME="${POSTGRES_DB:-postgres}"
DOCKER_NETWORK="${POSTGRES_NETWORK:-pg-local-net}"
SECRET_FILE="${POSTGRES_PASSWORD_SECRET_PATH:-${PROJECT_ROOT}/secrets/postgres_password}"
if [[ "${SECRET_FILE}" != /* ]]; then
  SECRET_FILE="${PROJECT_ROOT}/${SECRET_FILE#./}"
fi

MODE="summary"

usage() {
  cat <<EOF
Usage: $(basename "$0") [OPTIONS]

Display or export connection parameters for local applications and shell scripts.
By default, secrets are redacted. Use explicit flags to emit credentials for
consumption by local apps or shell scripts.

Options:
  --show-uri             Print raw postgresql:// connection URI (contains password)
  --export               Print shell export statements for PG* vars & DATABASE_URL
  --pgpass               Print a ~/.pgpass formatted entry (contains password)
  -d, --database DB      Override database name (default: \${POSTGRES_DB:-postgres})
  -U, --user USER        Override user name (default: \${POSTGRES_USER:-postgres})
  -h, --help             Show this help message
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --show-uri)
      MODE="uri"
      shift
      ;;
    --export)
      MODE="export"
      shift
      ;;
    --pgpass)
      MODE="pgpass"
      shift
      ;;
    -d|--database)
      DB_NAME="${2:?Missing value for $1}"
      shift 2
      ;;
    -U|--user)
      DB_USER="${2:?Missing value for $1}"
      shift 2
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "Error: Unknown option '$1'" >&2
      usage >&2
      exit 1
      ;;
  esac
done

read_password() {
  if [[ ! -f "${SECRET_FILE}" ]]; then
    echo "Error: Password secret file not found at '${SECRET_FILE}'. Run ./scripts/init-secrets.sh first." >&2
    exit 1
  fi
  tr -d '\r\n' < "${SECRET_FILE}"
}

case "${MODE}" in
  summary)
    cat <<EOF
PostgreSQL 18 Local Connection Info
-----------------------------------
Host (local apps)  : ${DB_HOST}
Port               : ${DB_PORT}
User               : ${DB_USER}
Database           : ${DB_NAME}
Docker Network     : ${DOCKER_NETWORK} (container host: postgres:5432)
Password Secret    : ${SECRET_FILE}
Redacted URI       : postgresql://${DB_USER}:<REDACTED>@${DB_HOST}:${DB_PORT}/${DB_NAME}

Shell script usage :
  eval "\$(./scripts/connection-info.sh --export)"
  ./scripts/psql.sh -c "SELECT version();"

App env usage      :
  DATABASE_URL="\$(./scripts/connection-info.sh --show-uri)"
EOF
    ;;
  uri)
    PASSWORD="$(read_password)"
    printf 'postgresql://%s:%s@%s:%s/%s\n' "${DB_USER}" "${PASSWORD}" "${DB_HOST}" "${DB_PORT}" "${DB_NAME}"
    ;;
  export)
    PASSWORD="$(read_password)"
    URI="postgresql://${DB_USER}:${PASSWORD}@${DB_HOST}:${DB_PORT}/${DB_NAME}"
    printf 'export PGHOST=%q\n' "${DB_HOST}"
    printf 'export PGPORT=%q\n' "${DB_PORT}"
    printf 'export PGUSER=%q\n' "${DB_USER}"
    printf 'export PGDATABASE=%q\n' "${DB_NAME}"
    printf 'export PGPASSWORD=%q\n' "${PASSWORD}"
    printf 'export DATABASE_URL=%q\n' "${URI}"
    ;;
  pgpass)
    PASSWORD="$(read_password)"
    printf '%s:%s:*:%s:%s\n' "${DB_HOST}" "${DB_PORT}" "${DB_USER}" "${PASSWORD}"
    ;;
esac
