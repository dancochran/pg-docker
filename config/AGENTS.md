# Container Configuration & Compose Rules (`config/`)

These rules apply specifically when working with container configuration files, environment templates, and Compose definitions:

1. **Activate `container-build-workflow`**: Follow [`skills/container-build-workflow/SKILL.md`](../skills/container-build-workflow/SKILL.md) when updating runtime configs, `compose.yaml`, or `.env.example`.
2. **No Hardcoded Secrets**:
   - Keep `.env.example` up to date with every required environment variable and safe placeholder values.
   - Never commit `.env`, TLS private keys, or credential files.
3. **Explicit Storage & Networking**:
   - Use named volumes or clearly documented bind mounts for persistent state; never store critical state only in the container's writable layer.
   - Define explicit user-defined bridge networks rather than relying on the default bridge network.
4. **Operational Defaults**:
   - Specify explicit `restart` policies (e.g., `unless-stopped`), `healthcheck` settings, and sensible logging/resource limits where appropriate.
   - Document any required host UID/GID ownership for bind-mounted config or data directories.
