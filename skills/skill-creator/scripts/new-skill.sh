#!/usr/bin/env bash
set -euo pipefail

if [[ $# -lt 1 ]]; then
  echo "Usage: $0 <skill-name> [description]" >&2
  echo "Example: $0 db-upgrade \"Use this skill when performing a major-version database container upgrade.\"" >&2
  exit 1
fi

SKILL_NAME="$1"
DESCRIPTION="${2:-Use this skill when performing ${SKILL_NAME} tasks.}"

if [[ ! "$SKILL_NAME" =~ ^[a-z0-9]+(-[a-z0-9]+)*$ ]]; then
  echo "Error: skill-name must be lowercase alphanumeric and hyphenated (e.g., 'db-upgrade')." >&2
  exit 1
fi

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
SKILL_DIR="${REPO_ROOT}/skills/${SKILL_NAME}"

if [[ -e "$SKILL_DIR" ]]; then
  echo "Error: Skill directory already exists at ${SKILL_DIR}" >&2
  exit 1
fi

mkdir -p "${SKILL_DIR}/scripts" "${SKILL_DIR}/references"

cat > "${SKILL_DIR}/SKILL.md" <<EOF
---
name: ${SKILL_NAME}
description: >-
  ${DESCRIPTION}
---

# ${SKILL_NAME}

## Preconditions

- List required container tooling, environment variables, or running services here.

## Workflow Steps

1. **Inspect current state**:
   - Run read-only discovery commands first (e.g., \`docker ps\`, \`docker context show\`).
2. **Execute change / action**:
   - Describe the exact commands or helper scripts in \`./scripts/\`.
3. **Verify**:
   - Define how the agent confirms the workflow succeeded (healthcheck, smoke test, or data verification).
EOF

echo "Scaffolded new skill at: ${SKILL_DIR}/SKILL.md"
