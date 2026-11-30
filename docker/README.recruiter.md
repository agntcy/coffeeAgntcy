# Recruiter Docker Build Instructions

The recruiter image is built from the shared `Dockerfile.python-agent` using the `agent-with-dirctl` target, which adds the `dirctl` binary, exposes port `8881`, and sets `ENABLE_HTTP=true`.

## Prerequisites

- **Run all commands from the repository root directory.**
- Install [Docker](https://www.docker.com/) and ensure it is running.

---

## Services

### Recruiter Agent (`Dockerfile.python-agent`, target `agent-with-dirctl`)

```bash
docker build \
  --target agent-with-dirctl \
  --build-arg PROJECT_PATH=coffeeAGNTCY/coffee_agents/recruiter \
  --build-arg UV_CACHE_ID=recruiter \
  --build-arg AGENT_SCRIPT=src/agent_recruiter/server/server.py \
  --build-arg APP_NAME=recruiter \
  -f docker/Dockerfile.python-agent \
  -t recruiter .
```

---

Alternatively, use `docker compose up` from `coffeeAGNTCY/coffee_agents/recruiter/docker/` or `coffeeAGNTCY/coffee_agents/lungo/`. The compose files set the correct target. No version build argument is needed: the Dockerfiles carry `NODE_VERSION` and `UV_VERSION` defaults that `task versions:sync` generates from `scripts/lib/versions.sh`, so a plain build uses the pinned versions.
