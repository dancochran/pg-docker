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
COMPOSE_PROJECT="${COMPOSE_PROJECT_NAME:-}"
TARGET_DB=""
AUTO_YES=false
SKIP_GLOBALS=false
BACKUP_FILE=""

usage() {
  cat <<EOF
Usage: $(basename "$0") [OPTIONS] <BACKUP_FILE>

Validate and restore a PostgreSQL 18 backup archive created by backup.sh.
Verifies the .sha256 checksum and tarball structure before touching live data,
and requires interactive confirmation unless --yes is passed.

Options:
  -d, --database NAME    Restore only a single database from the archive
  --skip-globals         Skip restoring cluster roles/globals (globals.sql)
  -y, --yes              Skip interactive confirmation prompt
  -p, --project NAME     Docker Compose project name
  -h, --help             Show this help message
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    -d|--database)
      TARGET_DB="${2:?Missing value for $1}"
      shift 2
      ;;
    --skip-globals)
      SKIP_GLOBALS=true
      shift
      ;;
    -y|--yes)
      AUTO_YES=true
      shift
      ;;
    -p|--project)
      COMPOSE_PROJECT="${2:?Missing value for $1}"
      shift 2
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    -*)
      echo "Error: Unknown option '$1'" >&2
      usage >&2
      exit 1
      ;;
    *)
      if [[ -n "${BACKUP_FILE}" ]]; then
        echo "Error: Unexpected argument '$1'" >&2
        usage >&2
        exit 1
      fi
      BACKUP_FILE="$1"
      shift
      ;;
  esac
done

if [[ -z "${BACKUP_FILE}" ]]; then
  echo "Error: Missing required <BACKUP_FILE> argument." >&2
  usage >&2
  exit 1
fi

if [[ ! -f "${BACKUP_FILE}" || ! -r "${BACKUP_FILE}" ]]; then
  echo "Error: Backup file '${BACKUP_FILE}' does not exist or is not readable." >&2
  exit 1
fi

COMPOSE_CMD=(docker compose -f "${PROJECT_ROOT}/compose.yaml")
if [[ -n "${COMPOSE_PROJECT}" ]]; then
  COMPOSE_CMD+=(-p "${COMPOSE_PROJECT}")
fi

pg_exec() {
  # shellcheck disable=SC2016
  "${COMPOSE_CMD[@]}" exec -T postgres sh -eu -c \
    'PGPASSWORD="$(cat "${POSTGRES_PASSWORD_FILE:-/run/secrets/postgres_password}")" exec "$@"' \
    -- "$@"
}

WORK_DIR=""
cleanup() {
  if [[ -n "${WORK_DIR}" && -d "${WORK_DIR}" ]]; then
    rm -rf "${WORK_DIR}"
  fi
}
trap cleanup EXIT

# 1. Verify checksum sidecar if present
CHECKSUM_FILE="${BACKUP_FILE}.sha256"
if [[ -f "${CHECKSUM_FILE}" ]]; then
  echo "Verifying SHA-256 checksum..."
  (
    cd "$(dirname "${BACKUP_FILE}")"
    sha256sum -c "$(basename "${CHECKSUM_FILE}")"
  )
else
  echo "Warning: No checksum sidecar found at '${CHECKSUM_FILE}'; continuing with archive validation." >&2
fi

# 2. Verify archive integrity and extract to temporary directory
if ! tar -tzf "${BACKUP_FILE}" >/dev/null 2>&1; then
  echo "Error: '${BACKUP_FILE}' is not a valid gzipped tar archive." >&2
  exit 1
fi

WORK_DIR="$(mktemp -d)"
tar -xzf "${BACKUP_FILE}" -C "${WORK_DIR}"

if [[ ! -s "${WORK_DIR}/globals.sql" || ! -s "${WORK_DIR}/databases.list" ]]; then
  echo "Error: Backup archive is missing required files (globals.sql / databases.list)." >&2
  exit 1
fi

mapfile -t ARCHIVE_DBS < "${WORK_DIR}/databases.list"
RESTORE_DBS=()

if [[ -n "${TARGET_DB}" ]]; then
  found=false
  for db in "${ARCHIVE_DBS[@]}"; do
    if [[ "${db}" == "${TARGET_DB}" ]]; then
      found=true
      break
    fi
  done
  if [[ "${found}" != true ]]; then
    echo "Error: Database '${TARGET_DB}' not found in backup archive. Available: ${ARCHIVE_DBS[*]}" >&2
    exit 1
  fi
  RESTORE_DBS=("${TARGET_DB}")
else
  RESTORE_DBS=("${ARCHIVE_DBS[@]}")
fi

for db in "${RESTORE_DBS[@]}"; do
  if [[ ! -s "${WORK_DIR}/dbs/${db}.dump" ]]; then
    echo "Error: Missing or empty dump file for database '${db}'." >&2
    exit 1
  fi
done

# 3. Verify target container is reachable
if ! pg_exec pg_isready -h 127.0.0.1 -p 5432 -U "${DB_USER}" >/dev/null 2>&1; then
  echo "Error: Target PostgreSQL container is not running or not ready." >&2
  exit 1
fi

# 4. Require explicit confirmation before mutating live data
SCOPE_DESC="full cluster (${RESTORE_DBS[*]})"
if [[ -n "${TARGET_DB}" ]]; then
  SCOPE_DESC="database '${TARGET_DB}'"
fi

if [[ "${AUTO_YES}" != true ]]; then
  read -r -p "This will overwrite ${SCOPE_DESC} from '$(basename "${BACKUP_FILE}")'. Continue? [y/N] " reply
  if [[ ! "${reply}" =~ ^[Yy]$ ]]; then
    echo "Aborted."
    exit 1
  fi
fi

# 5. Restore globals (skipping CREATE ROLE for active bootstrap superuser)
if [[ "${SKIP_GLOBALS}" != true && -z "${TARGET_DB}" ]]; then
  echo "Restoring cluster globals..."
  # Remove CREATE ROLE for the active bootstrap superuser so restore is idempotent
  # on both fresh and existing clusters without failing ON_ERROR_STOP=1.
  grep -Ev "^CREATE ROLE (\"?${DB_USER}\"?);$" "${WORK_DIR}/globals.sql" \
    | pg_exec psql -h 127.0.0.1 -p 5432 -U "${DB_USER}" -d postgres -v ON_ERROR_STOP=1 >/dev/null
fi

# 6. Restore each target database
for db in "${RESTORE_DBS[@]}"; do
  dump_path="${WORK_DIR}/dbs/${db}.dump"
  echo "Restoring database: ${db}"

  # Escape identifier double quotes for SQL safety
  quoted_db="\"${db//\"/\"\"}\""
  escaped_lit="${db//\'/\'\'}"

  # Terminate existing connections to target database (other than our session)
  pg_exec psql -h 127.0.0.1 -p 5432 -U "${DB_USER}" -d postgres -v ON_ERROR_STOP=1 \
    -c "SELECT pg_terminate_backend(pid) FROM pg_stat_activity WHERE datname = '${escaped_lit}' AND pid <> pg_backend_pid();" >/dev/null

  if [[ "${db}" == "postgres" ]]; then
    pg_exec pg_restore -h 127.0.0.1 -p 5432 -U "${DB_USER}" \
      --clean --if-exists --exit-on-error --dbname=postgres < "${dump_path}"
  else
    pg_exec psql -h 127.0.0.1 -p 5432 -U "${DB_USER}" -d postgres -v ON_ERROR_STOP=1 \
      -c "DROP DATABASE IF EXISTS ${quoted_db};" \
      -c "CREATE DATABASE ${quoted_db};" >/dev/null
    pg_exec pg_restore -h 127.0.0.1 -p 5432 -U "${DB_USER}" \
      --exit-on-error --dbname="${db}" < "${dump_path}"
  fi
done

# 7. Post-restore sanity check
echo "Running post-restore sanity check..."
pg_exec pg_isready -h 127.0.0.1 -p 5432 -U "${DB_USER}" >/dev/null
RESTORED_LIST="$(pg_exec psql -h 127.0.0.1 -p 5432 -U "${DB_USER}" -d postgres -At \
  -c "SELECT datname FROM pg_database WHERE datistemplate = false ORDER BY datname;" | tr '\n' ' ')"
echo "Restore complete. Available databases: ${RESTORED_LIST}"
