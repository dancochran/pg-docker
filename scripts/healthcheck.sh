#!/bin/sh
set -eu

exec pg_isready \
  -h 127.0.0.1 \
  -p 5432 \
  -U "${POSTGRES_USER:-postgres}" \
  -d "${POSTGRES_DB:-postgres}"
