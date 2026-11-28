#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

SECRET_FILE="${POSTGRES_PASSWORD_SECRET_PATH:-${PROJECT_ROOT}/secrets/postgres_password}"
ENV_FILE="${PROJECT_ROOT}/.env"
PASSWORD_LENGTH=36
FORCE=false
AUTO_YES=false
CREATE_ENV=true

usage() {
  cat <<EOF
Usage: $(basename "$0") [OPTIONS]

Idempotently generates a complex, URI-safe password for the default PostgreSQL
admin account and writes it with 0600 permissions to the secret file mounted via
POSTGRES_PASSWORD_FILE. Also bootstraps .env from .env.example if missing.

Options:
  --secret-file PATH   Target secret file path (default: ./secrets/postgres_password)
  --length N           Password length, minimum 16 (default: 36)
  --env-file PATH      Path to .env file to bootstrap if missing (default: ./.env)
  --no-env             Skip bootstrapping .env from .env.example
  -f, --force          Overwrite an existing password secret file
  -y, --yes            Skip confirmation prompt when used with --force
  -h, --help           Show this help message
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --secret-file)
      SECRET_FILE="${2:?Missing value for --secret-file}"
      shift 2
      ;;
    --length)
      PASSWORD_LENGTH="${2:?Missing value for --length}"
      shift 2
      ;;
    --env-file)
      ENV_FILE="${2:?Missing value for --env-file}"
      shift 2
      ;;
    --no-env)
      CREATE_ENV=false
      shift
      ;;
    -f|--force)
      FORCE=true
      shift
      ;;
    -y|--yes)
      AUTO_YES=true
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

if ! [[ "${PASSWORD_LENGTH}" =~ ^[0-9]+$ ]] || (( PASSWORD_LENGTH < 16 )); then
  echo "Error: --length must be an integer >= 16." >&2
  exit 1
fi

TMP_SECRET=""
cleanup() {
  if [[ -n "${TMP_SECRET}" && -f "${TMP_SECRET}" ]]; then
    rm -f "${TMP_SECRET}"
  fi
}
trap cleanup EXIT

generate_password() {
  local length="$1"
  local candidate=""
  local alphabet='A-Za-z0-9._~-'

  # Loop until candidate satisfies complexity (upper, lower, digit, symbol)
  # while remaining 100% URL-safe for postgresql:// connection strings.
  while true; do
    if command -v openssl >/dev/null 2>&1; then
      candidate="$(openssl rand "$((length * 4))" | LC_ALL=C tr -dc "${alphabet}" | head -c "${length}" || true)"
    else
      candidate="$(head -c "$((length * 4))" /dev/urandom | LC_ALL=C tr -dc "${alphabet}" | head -c "${length}" || true)"
    fi

    if [[ "${#candidate}" -eq "${length}" ]] \
      && [[ "${candidate}" =~ [A-Z] ]] \
      && [[ "${candidate}" =~ [a-z] ]] \
      && [[ "${candidate}" =~ [0-9] ]] \
      && [[ "${candidate}" =~ [._~-] ]]; then
      printf '%s' "${candidate}"
      return 0
    fi
  done
}

# Bootstrap .env from .env.example if requested and missing
if [[ "${CREATE_ENV}" == true && ! -f "${ENV_FILE}" && -f "${PROJECT_ROOT}/.env.example" ]]; then
  cp "${PROJECT_ROOT}/.env.example" "${ENV_FILE}"
  chmod 0600 "${ENV_FILE}"
  echo "Created ${ENV_FILE} from .env.example."
fi

SECRET_DIR="$(dirname "${SECRET_FILE}")"
mkdir -p "${SECRET_DIR}"
chmod 0700 "${SECRET_DIR}"

if [[ -f "${SECRET_FILE}" ]]; then
  if [[ "${FORCE}" != true ]]; then
    chmod 0600 "${SECRET_FILE}"
    echo "Password secret already exists at ${SECRET_FILE} (use --force to regenerate)."
    exit 0
  fi

  if [[ "${AUTO_YES}" != true ]]; then
    read -r -p "Overwrite existing password at '${SECRET_FILE}'? Existing DB volumes will NOT auto-update. Continue? [y/N] " reply
    if [[ ! "${reply}" =~ ^[Yy]$ ]]; then
      echo "Aborted."
      exit 1
    fi
  fi
fi

# Write atomically with 0600 permissions from creation
umask 077
TMP_SECRET="$(mktemp "${SECRET_DIR}/.tmp-postgres_password.XXXXXX")"
generate_password "${PASSWORD_LENGTH}" > "${TMP_SECRET}"
chmod 0600 "${TMP_SECRET}"
mv "${TMP_SECRET}" "${SECRET_FILE}"
TMP_SECRET=""

echo "Generated new complex PostgreSQL admin password at ${SECRET_FILE} (mode 0600)."
