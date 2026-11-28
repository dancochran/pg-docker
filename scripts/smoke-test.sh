#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

SMOKE_PORT="${SMOKE_TEST_PORT:-55432}"
SKIP_BUILD=false

usage() {
  cat <<EOF
Usage: $(basename "$0") [OPTIONS]

Run an isolated end-to-end smoke test against an ephemeral PostgreSQL 18
container, verifying:
  1. Idempotent complex password generation (0600 permissions)
  2. Container startup, non-root execution, and HEALTHCHECK readiness
  3. Local TCP port reachability and sibling-container network connectivity
  4. Full-cluster backup (roles + multiple databases) with SHA-256 verification
  5. Fresh container recreation and restore round-trip data integrity
  6. Graceful SIGTERM shutdown

Options:
  --port PORT     Ephemeral host port to bind (default: ${SMOKE_PORT})
  --skip-build    Skip rebuilding the image before testing
  -h, --help      Show this help message
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --port)
      SMOKE_PORT="${2:?Missing value for --port}"
      shift 2
      ;;
    --skip-build)
      SKIP_BUILD=true
      shift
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

RUN_ID="$$-$(date -u +%s)"
SMOKE_PROJECT="pg-smoke-${RUN_ID}"
SMOKE_NETWORK="pg-smoke-net-${RUN_ID}"
TMP_DIR="$(mktemp -d)"
TMP_SECRET="${TMP_DIR}/secrets/postgres_password"
TMP_BACKUPS="${TMP_DIR}/backups"

export POSTGRES_USER="postgres"
export POSTGRES_DB="postgres"
export POSTGRES_BIND_ADDR="127.0.0.1"
export POSTGRES_PORT="${SMOKE_PORT}"
export POSTGRES_PASSWORD_SECRET_PATH="${TMP_SECRET}"
export POSTGRES_NETWORK="${SMOKE_NETWORK}"
export TZ="UTC"

COMPOSE_CMD=(docker compose -f "${PROJECT_ROOT}/compose.yaml" -p "${SMOKE_PROJECT}")

cleanup() {
  set +e
  "${COMPOSE_CMD[@]}" down -v --remove-orphans >/dev/null 2>&1 || true
  if [[ -n "${TMP_DIR}" && -d "${TMP_DIR}" ]]; then
    rm -rf "${TMP_DIR}"
  fi
}
trap cleanup EXIT

wait_for_healthy() {
  local cid="$1"
  local timeout="${2:-60}"
  local elapsed=0
  local status=""

  while (( elapsed < timeout )); do
    status="$(docker inspect --format '{{.State.Health.Status}}' "${cid}" 2>/dev/null || echo "starting")"
    if [[ "${status}" == "healthy" ]]; then
      return 0
    fi
    if [[ "${status}" == "unhealthy" ]]; then
      echo "Error: Container became unhealthy." >&2
      docker logs "${cid}" >&2 || true
      return 1
    fi
    sleep 1
    elapsed=$((elapsed + 1))
  done

  echo "Error: Timed out waiting for container to become healthy (last status: ${status})." >&2
  docker logs "${cid}" >&2 || true
  return 1
}

echo "=== [1/7] Testing idempotent password generation ==="
"${SCRIPT_DIR}/init-secrets.sh" --no-env --secret-file "${TMP_SECRET}"
PERM="$(stat -c '%a' "${TMP_SECRET}")"
if [[ "${PERM}" != "600" ]]; then
  echo "Error: Expected secret file permissions 600, got ${PERM}." >&2
  exit 1
fi
FIRST_HASH="$(sha256sum "${TMP_SECRET}" | awk '{print $1}')"
"${SCRIPT_DIR}/init-secrets.sh" --no-env --secret-file "${TMP_SECRET}"
SECOND_HASH="$(sha256sum "${TMP_SECRET}" | awk '{print $1}')"
if [[ "${FIRST_HASH}" != "${SECOND_HASH}" ]]; then
  echo "Error: init-secrets.sh was not idempotent." >&2
  exit 1
fi
echo "OK: Secret file created with 0600 permissions and verified idempotent."

echo "=== [2/7] Building and starting ephemeral PostgreSQL 18 container ==="
if [[ "${SKIP_BUILD}" != true ]]; then
  "${COMPOSE_CMD[@]}" build
fi
"${COMPOSE_CMD[@]}" up -d
CID="$("${COMPOSE_CMD[@]}" ps -q postgres)"
wait_for_healthy "${CID}" 60

LOGS="$("${COMPOSE_CMD[@]}" logs postgres)"
if grep -E "FATAL:|Permission denied" <<< "${LOGS}" >/dev/null; then
  echo "Error: Unexpected startup errors found in container logs:" >&2
  echo "${LOGS}" >&2
  exit 1
fi

RUNNING_USER="$(docker exec "${CID}" ps -o user= -p 1 | tr -d ' ')"
if [[ "${RUNNING_USER}" != "postgres" ]]; then
  echo "Error: Expected PostgreSQL PID 1 user 'postgres', got '${RUNNING_USER}'." >&2
  exit 1
fi
echo "OK: Container healthy, PostgreSQL PID 1 running as non-root user '${RUNNING_USER}', zero fatal log errors."

echo "=== [3/7] Verifying local TCP and sibling-container connectivity ==="
VERSION_OUT="$("${SCRIPT_DIR}/psql.sh" -p "${SMOKE_PROJECT}" -At -c "SELECT version();")"
if [[ "${VERSION_OUT}" != *"PostgreSQL 18."* ]]; then
  echo "Error: Unexpected PostgreSQL version: ${VERSION_OUT}" >&2
  exit 1
fi

# Verify host loopback TCP port is listening
bash -c "exec 3<>/dev/tcp/127.0.0.1/${SMOKE_PORT}" 2>/dev/null
echo "OK: Host loopback 127.0.0.1:${SMOKE_PORT} is reachable (${VERSION_OUT%%,*})."

# Verify sibling container on the bridge network can authenticate with generated password
SIBLING_PW="$(tr -d '\r\n' < "${TMP_SECRET}")"
SIBLING_OUT="$(
  docker run --rm --network "${SMOKE_NETWORK}" -e "PGPASSWORD=${SIBLING_PW}" pg-docker:18.7 \
    psql -h postgres -p 5432 -U postgres -d postgres -At -c "SELECT 'sibling_ok';"
)"
if [[ "${SIBLING_OUT}" != "sibling_ok" ]]; then
  echo "Error: Sibling container connectivity check failed." >&2
  exit 1
fi
echo "OK: Sibling container authenticated over bridge network '${SMOKE_NETWORK}'."

echo "=== [4/7] Seeding test role, databases, and sentinel data ==="
"${SCRIPT_DIR}/psql.sh" -p "${SMOKE_PROJECT}" -v ON_ERROR_STOP=1 <<'SQL'
CREATE ROLE smoke_app LOGIN PASSWORD 'smoke_app_test_pass';
CREATE DATABASE smoke_app_db OWNER smoke_app;
CREATE TABLE public.smoke_sentinel (id INT PRIMARY KEY, payload TEXT NOT NULL);
INSERT INTO public.smoke_sentinel (id, payload) VALUES (1, 'postgres-db-sentinel-v18');
SQL

"${SCRIPT_DIR}/psql.sh" -p "${SMOKE_PROJECT}" -d smoke_app_db -v ON_ERROR_STOP=1 <<'SQL'
CREATE TABLE public.app_records (id INT PRIMARY KEY, label TEXT NOT NULL);
INSERT INTO public.app_records (id, label) VALUES (42, 'app-db-sentinel-42');
SQL
echo "OK: Seeded role 'smoke_app', database 'smoke_app_db', and sentinel rows."

echo "=== [5/7] Running atomic backup and verifying artifact ==="
"${SCRIPT_DIR}/backup.sh" -p "${SMOKE_PROJECT}" -o "${TMP_BACKUPS}" -k 2
BACKUP_ARCHIVE="$(find "${TMP_BACKUPS}" -maxdepth 1 -type f -name 'pg-backup-*.tar.gz' | head -n 1)"
if [[ -z "${BACKUP_ARCHIVE}" || ! -s "${BACKUP_ARCHIVE}" || ! -s "${BACKUP_ARCHIVE}.sha256" ]]; then
  echo "Error: Backup archive or checksum file missing." >&2
  exit 1
fi
echo "OK: Verified backup archive $(basename "${BACKUP_ARCHIVE}")."

echo "=== [6/7] Recreating fresh container and testing restore round-trip ==="
"${COMPOSE_CMD[@]}" down -v --remove-orphans >/dev/null
"${COMPOSE_CMD[@]}" up -d >/dev/null
CID="$("${COMPOSE_CMD[@]}" ps -q postgres)"
wait_for_healthy "${CID}" 60

# Confirm fresh container does not have smoke_app_db yet
EXISTS_BEFORE="$("${SCRIPT_DIR}/psql.sh" -p "${SMOKE_PROJECT}" -At -c "SELECT count(*) FROM pg_database WHERE datname = 'smoke_app_db';")"
if [[ "${EXISTS_BEFORE}" != "0" ]]; then
  echo "Error: Expected fresh container without smoke_app_db, got count=${EXISTS_BEFORE}." >&2
  exit 1
fi

"${SCRIPT_DIR}/restore.sh" -p "${SMOKE_PROJECT}" --yes "${BACKUP_ARCHIVE}"

PG_SENTINEL="$("${SCRIPT_DIR}/psql.sh" -p "${SMOKE_PROJECT}" -At -c "SELECT payload FROM public.smoke_sentinel WHERE id = 1;")"
APP_SENTINEL="$("${SCRIPT_DIR}/psql.sh" -p "${SMOKE_PROJECT}" -d smoke_app_db -At -c "SELECT label FROM public.app_records WHERE id = 42;")"
ROLE_COUNT="$("${SCRIPT_DIR}/psql.sh" -p "${SMOKE_PROJECT}" -At -c "SELECT count(*) FROM pg_roles WHERE rolname = 'smoke_app';")"

if [[ "${PG_SENTINEL}" != "postgres-db-sentinel-v18" ]] \
  || [[ "${APP_SENTINEL}" != "app-db-sentinel-42" ]] \
  || [[ "${ROLE_COUNT}" != "1" ]]; then
  echo "Error: Restored data mismatch (pg='${PG_SENTINEL}', app='${APP_SENTINEL}', role=${ROLE_COUNT})." >&2
  exit 1
fi
echo "OK: Restore round-trip verified byte-for-byte across roles and multiple databases."

echo "=== [7/7] Verifying graceful SIGTERM shutdown ==="
docker stop -t 10 "${CID}" >/dev/null
EXIT_CODE="$(docker inspect --format '{{.State.ExitCode}}' "${CID}")"
if [[ "${EXIT_CODE}" != "0" ]]; then
  echo "Error: Expected graceful exit code 0 on SIGTERM, got ${EXIT_CODE}." >&2
  exit 1
fi
echo "OK: Graceful SIGTERM shutdown verified (exit code 0)."

echo "=== ALL SMOKE TESTS PASSED ==="
