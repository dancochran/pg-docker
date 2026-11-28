#!/usr/bin/env bash
# PreToolUse hook that inspects shell commands before execution and prompts
# the user (ask/force_ask) or blocks (deny) high-risk Docker or host mutations.
#
# Dual-compatible with:
#   - Antigravity (.agents/hooks.json): reads .toolCall.args.CommandLine
#   - Claude Code (.claude/settings.json): reads .tool_input.command
set -euo pipefail

PAYLOAD="$(cat)"

# Detect harness format & extract command string
HARNESS="agy"
CMD=""

if command -v jq >/dev/null 2>&1; then
  if printf '%s' "$PAYLOAD" | jq -e '.tool_input.command != null' >/dev/null 2>&1; then
    HARNESS="claude"
    CMD="$(printf '%s' "$PAYLOAD" | jq -r '.tool_input.command // ""')"
  else
    HARNESS="agy"
    CMD="$(printf '%s' "$PAYLOAD" | jq -r '.toolCall.args.CommandLine // ""')"
  fi
else
  HARNESS="$(printf '%s' "$PAYLOAD" | python3 -c 'import sys, json; d=json.load(sys.stdin); print("claude" if "tool_input" in d else "agy")' 2>/dev/null || echo "agy")"
  CMD="$(printf '%s' "$PAYLOAD" | python3 -c 'import sys, json; d=json.load(sys.stdin); print(d.get("tool_input", {}).get("command") or d.get("toolCall", {}).get("args", {}).get("CommandLine", ""))' 2>/dev/null || true)"
fi

emit_decision() {
  local decision="$1" # allow | ask | deny
  local reason="${2:-}"

  if [[ "$HARNESS" == "claude" ]]; then
    cat <<EOF
{
  "hookSpecificOutput": {
    "hookEventName": "PreToolUse",
    "permissionDecision": "${decision}",
    "permissionDecisionReason": "${reason}"
  }
}
EOF
  else
    local agy_decision="$decision"
    [[ "$decision" == "ask" ]] && agy_decision="force_ask"
    if [[ -n "$reason" ]]; then
      cat <<EOF
{
  "decision": "${agy_decision}",
  "reason": "${reason}"
}
EOF
    else
      cat <<EOF
{
  "decision": "${agy_decision}"
}
EOF
    fi
  fi
}

# 1. Hard-deny catastrophic commands
# - Root filesystem deletion
if printf '%s' "$CMD" | grep -Eiq 'rm[[:space:]]+-[a-zA-Z]*r[a-zA-Z]*f[a-zA-Z]*[[:space:]]+/($|[[:space:]])|rm[[:space:]]+-[a-zA-Z]*f[a-zA-Z]*r[a-zA-Z]*[[:space:]]+/($|[[:space:]])'; then
  emit_decision "deny" "Blocked by docker-safety-gate: root filesystem deletion is forbidden."
  exit 0
fi

# - Unattended nuclear volume/system prunes
if printf '%s' "$CMD" | grep -Eiq 'docker[[:space:]]+volume[[:space:]]+prune.*(-f|--force)|docker[[:space:]]+system[[:space:]]+prune.*--volumes.*(-f|--force)|docker[[:space:]]+system[[:space:]]+prune.*(-f|--force).*--volumes'; then
  emit_decision "deny" "Blocked by docker-safety-gate: unattended forced volume pruning is forbidden. Remove -f/--force or delete specific volumes with confirmation."
  exit 0
fi

# - Privileged container mounting host root filesystem
if printf '%s' "$CMD" | grep -Eiq 'docker[[:space:]]+run.*--privileged.*(-v|--volume)[[:space:]]+/:' || \
   printf '%s' "$CMD" | grep -Eiq 'docker[[:space:]]+run.*(-v|--volume)[[:space:]]+/:.*--privileged'; then
  emit_decision "deny" "Blocked by docker-safety-gate: running a --privileged container with host root (/:...) mounted is forbidden."
  exit 0
fi

# 2. Force explicit user confirmation on destructive or high-impact Docker/data commands
# - Volume deletion or compose down with volumes
if printf '%s' "$CMD" | grep -Eiq 'docker[[:space:]]+(compose[[:space:]]+down|compose[[:space:]]+rm).*([[:space:]]-v([[:space:]]|$)|--volumes)|docker-compose[[:space:]]+down.*([[:space:]]-v([[:space:]]|$)|--volumes)|docker[[:space:]]+volume[[:space:]]+(rm|prune)'; then
  emit_decision "ask" "Destructive volume operation detected by docker-safety-gate. Confirm that deleting persistent container data is intended."
  exit 0
fi

# - System/image prune, pushing images, or privileged/host-namespace runs
if printf '%s' "$CMD" | grep -Eiq 'docker[[:space:]]+(system|image|builder)[[:space:]]+prune|docker[[:space:]]+push[[:space:]]|docker[[:space:]]+run.*(--privileged|--pid=host|--network=host)'; then
  emit_decision "ask" "High-impact Docker command detected by docker-safety-gate (prune, registry push, or elevated host privileges). Please confirm."
  exit 0
fi

# - Destructive SQL statements
if printf '%s' "$CMD" | grep -Eiq 'DROP[[:space:]]+(DATABASE|SCHEMA|TABLE)|TRUNCATE[[:space:]]+TABLE'; then
  emit_decision "ask" "Destructive SQL statement detected by docker-safety-gate. Please confirm target container and database."
  exit 0
fi

# 3. Default allow
emit_decision "allow"
