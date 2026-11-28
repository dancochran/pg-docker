---
name: skill-creator
description: >-
  Use this skill when the user asks to create a new agent skill, codify a
  container runbook, or package a repeatable operational workflow into skills/.
---

# Skill Creator

Use this skill to design, scaffold, and validate new modular skills in [`skills/`](../../skills/).

## 1. Anatomy of a Skill

Every skill lives in `skills/<skill-name>/` (exposed at `.agents/skills/<skill-name>/` and `.claude/skills/<skill-name>/` for automatic discovery):

```text
skills/<skill-name>/
├── SKILL.md          # Required: YAML frontmatter (name, description) + concise workflow steps
├── scripts/          # Optional: Executable helper scripts (bash, python) for deterministic tasks
├── references/       # Optional: Deep documentation loaded only on demand
├── examples/         # Optional: Golden Dockerfile, compose, or script examples
└── resources/        # Optional: Templates or static assets
```

## 2. Scaffolding a New Skill

1. Run the generator script [new-skill.sh](./scripts/new-skill.sh) with a hyphenated skill name and third-person trigger description:
   ```bash
   ./skills/skill-creator/scripts/new-skill.sh <skill-name> "Use this skill when..."
   ```
2. Edit the generated `skills/<skill-name>/SKILL.md` to fill in concrete workflow steps and verification commands.
3. Move any complex shell pipelines or validation checks into `skills/<skill-name>/scripts/` and make them executable (`chmod +x`).
4. Review the new skill against [skill-checklist.md](./references/skill-checklist.md).
