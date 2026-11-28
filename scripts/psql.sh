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

DB_USER="${POSTGRES_USER:-postgres}"
DB_NAME="${POSTGRES_DB:-postgres}"
COMPOSE_PROJECT="${COMPOSE_PROJECT_NAME:-}"
PSQL_ARGS=()

usage() {
  cat <<EOF
Usage: $(basename "$0") [OPTIONS] [-- PSQL_ARGS...]

Connect to the running PostgreSQL 18 container using psql without exposing
passwords on the command line or in host process lists. Automatically disables
TTY allocation when stdin is piped for safe use in shell scripts.

Options:
  -U, --user USER        PostgreSQL role name (default: \${POSTGRES_USER:-postgres})
  -d, --database DB      Database name (default: \${POSTGRES_DB:-postgres})
  -p, --project NAME     Docker Compose project name
  -h, --help             Show this help message

Examples:
  $(basename "$0")
  $(basename "$0") -c "SELECT version();"
  echo "SELECT current_database();" | $(basename "$0") -At
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    -U|--user)
      DB_USER="${2:?Missing value for $1}"
      shift 2
      ;;
    -d|--database)
      DB_NAME="${2:?Missing value for $1}"
      shift 2
      ;;
    -p|--project)
      COMPOSE_PROJECT="${2:?Missing value for $1}"
      shift 2
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    --)
      shift
      PSQL_ARGS+=("$@")
      break
      ;;
    *)
      PSQL_ARGS+=("$1")
      shift
      ;;
  esac
done

COMPOSE_CMD=(docker compose -f "${PROJECT_ROOT}/compose.yaml")
if [[ -n "${COMPOSE_PROJECT}" ]]; then
  COMPOSE_CMD+=(-p "${COMPOSE_PROJECT}")
fi

EXEC_FLAGS=()
if [[ ! -t 0 || ! -t 1 ]]; then
  EXEC_FLAGS+=(-T)
fi

# shellcheck disable=SC2016
exec "${COMPOSE_CMD[@]}" exec "${EXEC_FLAGS[@]}" postgres sh -eu -c \
  'PGPASSWORD="$(cat "${POSTGRES_PASSWORD_FILE:-/run/secrets/postgres_password}")" exec psql -h 127.0.0.1 -p 5432 "$@"' \
  -- -U "${DB_USER}" -d "${DB_NAME}" "${PSQL_ARGS[@]}"
