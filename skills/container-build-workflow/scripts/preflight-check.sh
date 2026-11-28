#!/usr/bin/env bash
set -euo pipefail

echo "=== Container Development Preflight Check ==="
echo "Timestamp : $(date -Is)"
echo "Host      : $(hostname)"
echo "User      : $(whoami)"
echo "Directory : $(pwd)"
echo ""

echo "--- Installed Container & Script Tooling ---"
for cmd in docker podman hadolint trivy syft dive shellcheck jq yq make git; do
  if command -v "$cmd" >/dev/null 2>&1; then
    version_line="$("$cmd" --version 2>&1 | grep -v '^WARNING:' | grep -v '^$' | head -n 1 || true)"
    printf "  [OK] %-14s %s\n" "$cmd" "$version_line"
  else
    printf "  [--] %-14s (not installed)\n" "$cmd"
  fi
done

if command -v docker >/dev/null 2>&1; then
  echo ""
  echo "--- Docker Plugins & Context (Read-Only) ---"
  if docker compose version >/dev/null 2>&1; then
    printf "  [OK] %-14s %s\n" "compose" "$(docker compose version 2>&1 | head -n 1)"
  else
    printf "  [--] %-14s (not installed)\n" "compose"
  fi

  if docker buildx version >/dev/null 2>&1; then
    printf "  [OK] %-14s %s\n" "buildx" "$(docker buildx version 2>&1 | head -n 1)"
  else
    printf "  [--] %-14s (not installed)\n" "buildx"
  fi

  docker_ctx="$(docker context show 2>/dev/null || echo 'unknown')"
  echo "  Active Context     : ${docker_ctx}"

  if docker info >/dev/null 2>&1; then
    server_ver="$(docker info --format '{{.ServerVersion}}' 2>/dev/null || echo 'unknown')"
    os_arch="$(docker info --format '{{.OSType}}/{{.Architecture}}' 2>/dev/null || echo 'unknown')"
    echo "  Daemon Status      : reachable (server=${server_ver}, platform=${os_arch})"
  else
    echo "  Daemon Status      : NOT reachable (is dockerd running / do you have socket permissions?)"
  fi
fi

echo ""
echo "--- Workspace Files ---"
for f in Dockerfile compose.yaml docker-compose.yml .dockerignore .env.example Makefile; do
  if [[ -e "$f" ]]; then
    echo "  [OK] $f"
  fi
done

if command -v git >/dev/null 2>&1 && git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  branch="$(git branch --show-current 2>/dev/null || echo 'detached')"
  dirty="$(git status --porcelain | wc -l)"
  echo "  Git Status         : branch=${branch}, modified_files=${dirty}"
fi
