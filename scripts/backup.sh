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
OUTPUT_DIR="${BACKUP_DIR:-${PROJECT_ROOT}/backups}"
if [[ "${OUTPUT_DIR}" != /* ]]; then
  OUTPUT_DIR="${PROJECT_ROOT}/${OUTPUT_DIR#./}"
fi
KEEP_COUNT="${BACKUP_KEEP_COUNT:-7}"
COMPOSE_PROJECT="${COMPOSE_PROJECT_NAME:-}"

usage() {
  cat <<EOF
Usage: $(basename "$0") [OPTIONS]

Create an atomic, checksummed full-cluster logical backup of PostgreSQL 18.
Captures cluster globals (roles/grants) via pg_dumpall --globals-only and each
non-template database via pg_dump --format=custom, verifies every dump with
pg_restore --list, writes a .sha256 sidecar, and optionally prunes old backups.

Options:
  -o, --output-dir DIR   Directory to store backups (default: \${BACKUP_DIR:-./backups})
  -k, --keep N           Number of recent backups to retain; 0 disables pruning (default: ${KEEP_COUNT})
  -p, --project NAME     Docker Compose project name
  -h, --help             Show this help message
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    -o|--output-dir)
      OUTPUT_DIR="${2:?Missing value for $1}"
      shift 2
      ;;
    -k|--keep)
      KEEP_COUNT="${2:?Missing value for $1}"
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
    *)
      echo "Error: Unknown option '$1'" >&2
      usage >&2
      exit 1
      ;;
  esac
done

if ! [[ "${KEEP_COUNT}" =~ ^[0-9]+$ ]]; then
  echo "Error: --keep must be a non-negative integer." >&2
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
TMP_ARCHIVE=""
cleanup() {
  if [[ -n "${WORK_DIR}" && -d "${WORK_DIR}" ]]; then
    rm -rf "${WORK_DIR}"
  fi
  if [[ -n "${TMP_ARCHIVE}" && -f "${TMP_ARCHIVE}" ]]; then
    rm -f "${TMP_ARCHIVE}"
  fi
}
trap cleanup EXIT

mkdir -p "${OUTPUT_DIR}"

# Confirm PostgreSQL container is ready before starting
if ! pg_exec pg_isready -h 127.0.0.1 -p 5432 -U "${DB_USER}" >/dev/null 2>&1; then
  echo "Error: PostgreSQL container is not running or not ready." >&2
  exit 1
fi

TIMESTAMP="$(date -u +%Y%m%dT%H%M%SZ)"
WORK_DIR="$(mktemp -d "${OUTPUT_DIR}/.tmp-work-${TIMESTAMP}.XXXXXX")"
mkdir -p "${WORK_DIR}/dbs"

echo "Starting PostgreSQL cluster backup (${TIMESTAMP})..."

# 1. Dump cluster globals (roles, tablespaces)
pg_exec pg_dumpall -h 127.0.0.1 -p 5432 -U "${DB_USER}" --globals-only > "${WORK_DIR}/globals.sql"
if [[ ! -s "${WORK_DIR}/globals.sql" ]]; then
  echo "Error: globals.sql dump is empty." >&2
  exit 1
fi

# 2. Discover all non-template databases
mapfile -t DATABASES < <(
  pg_exec psql -h 127.0.0.1 -p 5432 -U "${DB_USER}" -d postgres -At \
    -c "SELECT datname FROM pg_database WHERE datistemplate = false ORDER BY datname;"
)

if [[ "${#DATABASES[@]}" -eq 0 ]]; then
  echo "Error: No non-template databases found to back up." >&2
  exit 1
fi

printf '%s\n' "${DATABASES[@]}" > "${WORK_DIR}/databases.list"

# 3. Dump and verify each database in custom format
for db in "${DATABASES[@]}"; do
  dump_path="${WORK_DIR}/dbs/${db}.dump"
  echo "  Dumping database: ${db}"
  pg_exec pg_dump -h 127.0.0.1 -p 5432 -U "${DB_USER}" --format=custom --blobs --dbname="${db}" > "${dump_path}"

  if [[ ! -s "${dump_path}" ]]; then
    echo "Error: Dump for database '${db}' is empty." >&2
    exit 1
  fi

  # Verify archive readability via pg_restore --list
  if ! pg_exec pg_restore --list < "${dump_path}" >/dev/null; then
    echo "Error: Dump verification failed for database '${db}'." >&2
    exit 1
  fi
done

PG_VERSION="$(pg_exec psql -h 127.0.0.1 -p 5432 -U "${DB_USER}" -d postgres -At -c "SELECT version();")"
cat > "${WORK_DIR}/metadata.txt" <<EOF
timestamp_utc=${TIMESTAMP}
postgres_user=${DB_USER}
database_count=${#DATABASES[@]}
postgres_version=${PG_VERSION}
EOF

# 4. Pack atomically into the destination directory and verify tarball integrity
FINAL_ARCHIVE="${OUTPUT_DIR}/pg-backup-${TIMESTAMP}.tar.gz"
TMP_ARCHIVE="${OUTPUT_DIR}/.tmp-pg-backup-${TIMESTAMP}.tar.gz"

tar -czf "${TMP_ARCHIVE}" -C "${WORK_DIR}" .
if [[ ! -s "${TMP_ARCHIVE}" ]] || ! tar -tzf "${TMP_ARCHIVE}" >/dev/null; then
  echo "Error: Created backup archive failed integrity verification." >&2
  exit 1
fi

mv "${TMP_ARCHIVE}" "${FINAL_ARCHIVE}"
TMP_ARCHIVE=""

# 5. Write sidecar SHA-256 checksum
(
  cd "${OUTPUT_DIR}"
  sha256sum "$(basename "${FINAL_ARCHIVE}")" > "$(basename "${FINAL_ARCHIVE}").sha256"
)

echo "Backup complete: ${FINAL_ARCHIVE}"
echo "Checksum file  : ${FINAL_ARCHIVE}.sha256"

# 6. Optional retention pruning (only after new backup succeeded)
if (( KEEP_COUNT > 0 )); then
  mapfile -t ALL_BACKUPS < <(find "${OUTPUT_DIR}" -maxdepth 1 -type f -name 'pg-backup-*.tar.gz' | sort -r)
  if (( ${#ALL_BACKUPS[@]} > KEEP_COUNT )); then
    for old_backup in "${ALL_BACKUPS[@]:KEEP_COUNT}"; do
      rm -f "${old_backup}" "${old_backup}.sha256"
      echo "Pruned old backup: $(basename "${old_backup}")"
    done
  fi
fi
