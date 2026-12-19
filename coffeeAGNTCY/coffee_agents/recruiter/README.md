# Agent Recruiter

Discover, evaluate, and dynamically recruit agents for on-demand task execution.

## Table of Contents

- [Overview](#overview)
- [Getting Started](#getting-started)
  - [Prerequisites](#prerequisites)
  - [Installation](#installation)
  - [LLM Configuration](#llm-configuration)
  - [Agent Directory Service](#agent-directory-service)
  - [A2A Server](#a2a-server)
- [Architecture](#architecture)
- [Deployment](#deployment)
  - [Docker Compose](#docker-compose-recommended)
  - [Service Endpoints](#service-endpoints)
- [Testing](#testing)
- [Claude Code Plugin](#claude-code-plugin)
  - [Plugin Installation](#plugin-installation)
  - [Plugin Commands](#plugin-commands)
  - [Skills vs Sub-Agents](#skills-vs-sub-agents)
  - [`a2a-send` CLI Tool](#a2a-send-cli-tool)

## Overview

Agent Recruiter is a multi-agent system that helps find, evaluate, and recruit agents from the [AGNTCY Directory Service](https://github.com/agntcy/dir) based on specified criteria:

1. **Request**: User asks the Recruiter to find agents based on skills, name, or semantic query
2. **Search**: Recruiter searches the directory for matching agents using MCP tools
3. **Evaluate**: Recruiter optionally evaluates candidates by connecting via A2A protocol and running user-provided evaluation scenarios
4. **Return**: Search results with agent records (A2A cards) and evaluation transcripts with pass/fail scores

Evaluation uses a two-level agentic architecture built on Google ADK: an outer orchestration agent discovers candidates and delegates to inner evaluator agents that conduct live conversations over A2A. A judge LLM scores each conversation for policy compliance. The system supports both single-turn fast evaluation and multi-turn deep testing, with real-time streaming of progress.

## Getting Started

### Prerequisites

- Python 3.12+
- [uv](https://docs.astral.sh/uv/) package manager
- Docker (for local services and deployment)
- Litellm compatible LLM provider

### Installation

```bash
# Clone the repository
git clone https://github.com/agntcy/coffee_agents.git
cd coffee_agents/recruiter

# Install dependencies
uv sync

# Install with dev dependencies
uv sync --extra dev

# Copy environment template and configure
cp .env.example .env
# Edit .env with your API keys
```

#### LLM Configuration

Agent Recruiter uses [LiteLLM](https://docs.litellm.ai/) to manage LLM connections. Configure your provider in `.env`:

```env
LLM_MODEL="openai/gpt-4o"
OPENAI_API_KEY=<your_api_key>
```

See [docs/llm_configuration.md](docs/llm_configuration.md) for more providers (Azure, GROQ, NVIDIA NIM, etc.).

### Agent Directory Service

The recruiter agent searches for agents in AGNTCY's [Directory Service (dir)](https://github.com/agntcy/dir) - a
decentralized platform for publishing, discovering, and exchanging agent information across a peer-to-peer network. It
enables agents to publish structured metadata describing their capabilities using OASF standards, with cryptographic
mechanisms for data integrity and provenance tracking. See the [dir
README](https://github.com/agntcy/dir/blob/main/README.md) for full documentation.

**Connect to an existing directory server:**

```bash
DIRECTORY_CLIENT_SERVER_ADDRESS="localhost:8888"
DIRECTORY_CLIENT_TLS_SKIP_VERIFY="true"
```

**Or run locally via Docker Compose:**

Directory stack uses **AGNTCY Directory v1.8.0** (`ghcr.io/agntcy/dir-apiserver:v1.8.0`), **PostgreSQL** (`postgres:16.6-bookworm`), **Zot** `v2.1.15`, and optional **`dir-mcp-server`** (`ghcr.io/agntcy/dir-mcp`, pinned in the compose file) for `MCP_CONNECTION_MODE=docker`.

```bash
# Minimal: Postgres + Zot + API (and optionally MCP for docker-mode MCP)
docker compose -f docker/docker-compose.yaml up -d postgres zot dir-api-server dir-mcp-server
```

**Running the recruiter outside Docker (local `dir-mcp` binary):**

The recruiter looks up the `dir-mcp` binary with `shutil.which("dir-mcp")`, so it must be on `PATH`. From the repository root, `task setup` installs the pinned, checksum-verified binary into `.tools/bin/dir-mcp`, and `source scripts/env.sh` puts it on `PATH` for the current shell:

```bash
task setup
source scripts/env.sh
```

As a fallback, download the asset `mcp-server-<os>-<arch>` from <https://github.com/agntcy/dir-mcp/releases>, save it as `dir-mcp`, make it executable and put it on `PATH`.

#### Tests

The Directory related tests need the Directory CLI.  
The integration tests automatically download **`dirctl` v1.8.0** (see `DIRCTL_VERSION` in `tests/integration/conftest.py`) if they cannot find `dirctl` in `$PATH` or in the `recruiter/bin` folder.  
If you want to download it globally on your system, you can use Homebrew:

```bash
# MacOS
brew tap agntcy/dir https://github.com/agntcy/dir/ && brew install dirctl
```

### A2A Server

Run the agent as an A2A (Agent-to-Agent) protocol server for production use:

```bash
# Start the A2A server
uv run python src/agent_recruiter/server/server.py

# Server starts at http://localhost:8881
```

The server is a Starlette app built on `a2a-sdk` 1.x and served with uvicorn on port 8881 (all interfaces by default). Its JSON-RPC endpoint (`/`) speaks A2A v1.0 only: v0.3 compatibility is off, so a v0.3 client (`message/send`) gets a "method not found" error. The agent card lists a single `1.0` JSON-RPC interface and is served at both `/.well-known/agent-card.json` and `/.well-known/agent.json`. The Lungo recruiter supervisor speaks v1.0.

The URL in the card is the address clients dial, not the address the server binds to, so set it to a host name that clients can resolve:

| Variable              | Default                 | Meaning                                                                                                  |
| --------------------- | ----------------------- | -------------------------------------------------------------------------------------------------------- |
| `RECRUITER_AGENT_URL` | `http://localhost:8881` | URL published in the agent card, for example `http://recruiter:8881` inside a compose network or cluster |
| `RECRUITER_BIND_HOST` | `0.0.0.0`               | Interface the server listens on                                                                          |
| `RECRUITER_PORT`      | `8881`                  | Port the server listens on                                                                               |

The server refuses to start (exit code 1) when `RECRUITER_AGENT_URL` has a wildcard host such as `0.0.0.0`, and logs a warning when it points at `localhost` inside a container or pod, because no other service can reach that address. An empty value is treated as unset.

Directory records of agents that listen on every interface publish their HTTP address as a bind address, for example `http://0.0.0.0:9998`. From the recruiter that address is the recruiter itself, and the evaluator fetches the agent card from it before anything else. When a record carries a wildcard or loopback host, the recruiter replaces it with `RECRUITER_DISCOVERED_AGENT_HOST` and keeps the port and path:

| Variable                          | Default     | Meaning                                                                                                                                                                                                                                              |
| --------------------------------- | ----------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `RECRUITER_DISCOVERED_AGENT_HOST` | `localhost` | Host used instead of `0.0.0.0`, `::`, `127.0.0.1`, `::1` or `localhost` in the HTTP address of a discovered agent. In Docker Compose use `host.docker.internal` for agents whose ports are published on the host. An empty value is treated as unset |

The port is not changed, so the record must carry the port the agent is reachable on.

#### Verify the Server

```bash
# Check agent card (also served at /.well-known/agent.json)
curl http://localhost:8881/.well-known/agent-card.json

# Expected response:
{
  "name": "RecruiterAgent",
  "description": "An agent that helps find and recruit other agents based on specified criteria.",
  "supportedInterfaces": [
    {"url": "http://localhost:8881", "protocolBinding": "JSONRPC", "protocolVersion": "1.0"}
  ],
  "version": "1.0.0",
  ...
}
```

## Architecture

<img src="./docs/architecture.svg" alt="Agent Recruiter Architecture Diagram" />

```
src/agent_recruiter/
├── recruiter/           # Main orchestrator (RecruiterTeam)
├── agent_registries/    # Registry search agent with MCP tools
├── interviewers/        # Main evaluation agent
├── plugins/             # ADK plugins (tool caching)
├── server/              # A2A server implementation
└── common/              # Logging and utilities
```

### Key Components

- **RecruiterTeam**: Main entry point, coordinates sub-agents using Google ADK
- **RegistrySearchAgent**: Searches AGNTCY Directory via MCP tools
- **EvaluationAgent**: Orchestrates LLM-driven agent evaluation against policy scenarios
- **A2A Server**: Exposes the agent via A2A protocol

## Deployment

### Docker Compose (Recommended)

Deploy the full stack including the recruiter agent:

```bash
# Build and start all services (from the recruiter agent project root)
docker compose -f docker/docker-compose.yaml up --build

# Or run in background
docker compose -f docker/docker-compose.yaml up --build -d
```

This starts:

- **postgres**: PostgreSQL for directory metadata (`directory` database)
- **dir-api-server**: Agent Directory Service API (`ghcr.io/agntcy/dir-apiserver:v1.8.0`)
- **dir-mcp-server**: MCP bridge for Docker-mode MCP (`ghcr.io/agntcy/dir-mcp`, pinned in the compose file)
- **zot**: OCI artifact registry for agent storage (`ghcr.io/project-zot/zot:v2.1.15`)
- **recruiter-agent**: The recruiter agent A2A server

#### Service Endpoints

| Service         | Port       | Description                                   |
| --------------- | ---------- | --------------------------------------------- |
| dir-api-server  | 8888       | Directory gRPC API                            |
| postgres        | (internal) | PostgreSQL; not exposed in compose by default |
| recruiter-agent | 8881       | A2A server endpoint                           |
| zot             | 5555       | OCI registry (host maps to container 5000)    |

## Testing

Tests require the Directory services to be running. There are `pytest` fixtures that deal with setup and teardown automatically.

To manually start the required Directory services:

```bash
# Start directory services (Postgres + Zot + API; include dir-mcp-server if using MCP docker mode)
docker compose -f docker/docker-compose.yaml up -d postgres zot dir-api-server dir-mcp-server
```

Tests that run the MCP toolset from a local binary (not Docker) need `dir-mcp` on `PATH`: run `task setup` and `source scripts/env.sh` from the repository root (see [Agent Directory Service](#agent-directory-service) above), or use the manual download described there.

### Test directories

| Directory                    | Purpose                                           |
| ---------------------------- | ------------------------------------------------- |
| `tests/unit/`                | Mocks only                                        |
| `tests/integration/`         | Docker-compose session; no live webserver; no LLM |
| `tests/integration/live/`    | Subprocess HTTP against live A2A server; no LLM   |
| `tests/integration/llm/`     | Docker + LLM credentials (needs `.env`), marked `llm` |
| `tests/integration/helpers/` | Docker/process helpers (not collected as tests)   |

<!-- alphabetize-exempt: directories follow the test-tree hierarchy (parent before children) -->

### Run tests

From the recruiter package root:

```bash
uv run pytest -v
```

Run a subset by directory:

```bash
uv run pytest tests -m "not llm" -v     # what CI runs
uv run pytest tests -m llm -v            # needs Docker and LLM settings in .env
```

### Run integration tests (targeted)

Integration tests require the Directory services and test against the A2A server:

```bash
# A2A server tests (search, streaming, evaluation; needs LLM)
uv run pytest tests/integration/llm/test_a2a.py -v

# Sample agent card smoke test (live subprocess HTTP)
uv run pytest tests/integration/live/test_sample_agent_card.py -v
```

### Test Descriptions

| Test File                                           | Description                                                       |
| --------------------------------------------------- | ----------------------------------------------------------------- |
| `tests/unit/test_cache_config.py`                   | Cache settings read from the environment (no Docker, no LLM)      |
| `tests/integration/live/test_sample_agent_card.py`  | Sample agent card smoke test                                      |
| `tests/integration/llm/test_a2a.py`                 | A2A server integration tests (search, streaming, evaluation flow) |
| `tests/integration/llm/test_agent_evaluator_llm.py` | Agent evaluation scenario tests (LLM)                             |

## Claude Code Plugin

The [`coding-agent-integrations/claude-code/`](./coding-agent-integrations/claude-code/) directory contains **agntcy-discover-connect** - a [Claude Code](https://docs.anthropic.com/en/docs/claude-code) plugin that brings the recruiter's agent discovery capabilities directly into the Claude Code CLI. Instead of running the recruiter as a standalone A2A service, this plugin lets you search the AGNTCY directory, preview candidates, and connect remote A2A agents as skills or sub-agents - all from within a Claude Code session.

### Plugin Installation

**Local development (from `recruiter/coding-agent-integrations/claude-code/`):**

```bash
cd coding-agent-integrations/claude-code

# Build the a2a-send CLI tool
pushd plugin/scripts/a2a-send && go build -o a2a-send . && popd

# Launch Claude Code with the plugin
claude --plugin-dir ./plugin
```

**Prerequisites:** [Claude Code CLI](https://docs.anthropic.com/en/docs/claude-code), [`dirctl`](https://github.com/agntcy/dir-ctl), [Go 1.23+](https://go.dev/dl/) (to build `a2a-send`), and [`jq`](https://stedolan.github.io/jq/) for record parsing.

### Plugin Commands

| Command                         | Description                                                                                                                                 |
| ------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------- |
| **`/recruit <query>`**          | Search the AGNTCY directory for agents matching your query, preview candidates in a summary table, and connect them as skills or sub-agents |
| **`/a2a-send <url> <message>`** | Send a message directly to any A2A agent endpoint for quick testing or one-off communication                                                |

**Example usage:**

```
/recruit Can you find an agent named Brazil Coffee Farm?
/a2a-send http://localhost:9999 "What is the current coffee yield?"
```

**`/recruit` workflow:**

1. Searches the directory using multiple strategies (skill match, domain match, name wildcard, DHT routing)
2. Presents discovered agents in a summary table
3. User picks which agents to connect
4. User chooses creation mode: **skill** (recommended) or **sub-agent**

### Skills vs Sub-Agents

The plugin can connect remote agents in two modes:

| Mode                    | How it works                                                                         | Invoke with                             | Pros                                                             |
| ----------------------- | ------------------------------------------------------------------------------------ | --------------------------------------- | ---------------------------------------------------------------- |
| **Skill** (recommended) | Creates `.claude/skills/<name>/SKILL.md` - the parent model runs `a2a-send` directly | `/agent-name <message>`                 | Available immediately, no intermediary model to refuse requests  |
| **Sub-agent**           | Creates `.claude/agents/<name>.md` - Claude Code spawns a separate model             | Natural language: "Use the agent to..." | More autonomous, but may refuse to forward out-of-scope requests |

> **Tip:** Start with skills. If a sub-agent refuses to forward requests the remote agent can handle, delete the sub-agent and re-run `/recruit` to create a skill instead.

> **Note:** If a newly created skill doesn't appear as a slash command, start a new Claude Code session (`/exit` or `Ctrl+C` twice, then relaunch `claude`) for it to be picked up.

**Managing recruited agents:**

```bash
# Remove a skill
rm -rf .claude/skills/brazil-coffee-farm/

# Remove a sub-agent
rm .claude/agents/brazil-coffee-farm.md
```

### Plugin Structure

```
coding-agent-integrations/claude-code/plugin/
├── .claude-plugin/
│   └── plugin.json              # Plugin manifest
├── commands/
│   ├── recruit.md               # /recruit slash command
│   └── a2a-send.md              # /a2a-send slash command
├── hooks/
├── scripts/
│   ├── a2a-send/                # Go CLI tool (a2a-go SDK)
│   │   ├── main.go
│   │   ├── go.mod
│   │   └── go.sum
├── skills/
│   └── a2a-protocol/            # A2A protocol knowledge skill
│       ├── SKILL.md
│       └── references/
│           ├── oasf-structure.md
│           ├── a2a-protocol-cheatsheet.md
│           ├── error-handling.md
│           └── dirctl-search.md
└── docs/
```

## Advanced Usage

For benchmarking, caching configuration, agentic evaluation internals, ADK web development, and A2A response format details, see [docs/advanced-usage.md](./docs/advanced-usage.md).
