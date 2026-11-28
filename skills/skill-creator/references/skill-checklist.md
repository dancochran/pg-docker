# Skill Quality Checklist

Before considering a skill complete, verify:

1. **YAML Frontmatter**:
   - `name` matches the folder name (`lowercase-hyphenated`).
   - `description` starts with `"Use this skill when..."` and clearly states **what** it does and **when** to trigger it.
2. **Progressive Disclosure**:
   - `SKILL.md` is concise (under ~150 lines) and focused on actionable steps.
   - Reference tables, long schemas, or detailed patterns are placed in `references/` and linked via relative Markdown links (`[manual.md](./references/manual.md)`).
3. **Deterministic Scripts**:
   - Repetitive or fragile multi-command pipelines are wrapped in `scripts/` with `set -euo pipefail` and `chmod +x`.
4. **Built-in Verification**:
   - The final step of `SKILL.md` tells the agent how to prove the task succeeded (e.g., smoke test, backup/restore round-trip, healthcheck, or linter output).
