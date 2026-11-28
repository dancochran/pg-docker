---
name: container-build-workflow
description: >-
  Use this skill when designing, authoring, linting, building, scanning, or
  smoke-testing a Dockerfile, compose.yaml, or container image.
---

# Container Build & Verification Workflow

Follow this disciplined **Preflight -> Design -> Lint -> Build & Scan -> Smoke Test -> Verify** loop for all container image work.

## Step 1: Preflight & Docker Context Check

Before building or running containers, verify installed container tooling, Docker daemon status, and the active Docker context:

```bash
./skills/container-build-workflow/scripts/preflight-check.sh
```

Confirm you are targeting the intended Docker daemon/context (e.g., local `default` vs remote host).

## Step 2: Design & Author Container Files

Draft or update `Dockerfile`, `.dockerignore`, `compose.yaml`, and `.env.example` following [dockerfile-patterns.md](./references/dockerfile-patterns.md):
- Pin explicit base image versions (avoid `:latest`).
- Use multi-stage builds when compiling binaries or installing build-time dependencies.
- Run as a dedicated non-root `USER` (with fixed UID/GID if host volume permissions matter).
- Use JSON-array (`exec` form) `ENTRYPOINT`/`CMD` so PID 1 receives `SIGTERM` cleanly.
- Include a meaningful `HEALTHCHECK` and OCI `org.opencontainers.image.*` labels.
- Keep `.dockerignore` strict so `.git`, `.env`, `.agents/`, `.claude/`, `skills/`, and `backups/` never enter the build context.

## Step 3: Static Lint & Config Validation

Run offline checks before building:

```bash
# Lint Dockerfile (if hadolint is installed)
hadolint Dockerfile

# Validate Compose syntax and resolved config (if compose.yaml exists)
docker compose config --quiet

# Lint any shell scripts copied into the image
bash -n scripts/*.sh 2>/dev/null || true
shellcheck scripts/*.sh 2>/dev/null || true
```

## Step 4: Build & Inspect Image

1. Build the image (with BuildKit enabled):
   ```bash
   docker build -t <image-name>:dev .
   ```
   Or via Compose:
   ```bash
   docker compose build
   ```
2. Inspect image size, user, entrypoint, and layers:
   ```bash
   docker image inspect <image-name>:dev --format 'Size={{.Size}} User={{.Config.User}} Entrypoint={{.Config.Entrypoint}} Cmd={{.Config.Cmd}}'
   docker history <image-name>:dev
   ```
3. Run vulnerability scanning if `trivy` is installed:
   ```bash
   trivy image --severity HIGH,CRITICAL <image-name>:dev
   ```

## Step 5: Isolated Smoke Test & Graceful Shutdown

Verify the built container in an isolated test project/network before declaring it ready:
1. Start the container with test environment variables (never against production volumes).
2. Wait for the `HEALTHCHECK` status to report `healthy` (`docker inspect --format '{{.State.Health.Status}}' <container>`).
3. Inspect container logs (`docker logs <container>`) and confirm zero startup errors or permission failures.
4. Exercise the primary service interface (e.g., HTTP probe, DB query, CLI command).
5. Verify graceful shutdown on `SIGTERM` (`docker stop -t 10 <container>` exits cleanly without being SIGKILLed).
6. Clean up ephemeral test containers and temporary test networks.

## Step 6: Record Decisions & Update Project Metadata

- Update Section 6 of [`AGENTS.md`](../../AGENTS.md) if ports, volumes, base images, or standard commands changed.
- Record non-trivial base image, privilege, or storage choices in [`docs/adr/`](../../docs/adr/).
