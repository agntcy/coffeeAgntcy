# Lungo Test Suite

## Scope

The suite validates:

- Auction Supervisor flows (inventory, orders, invalid prompts) over SLIM and NATS: LLM cases in `tests/integration/llm/`, docker-only checks in `tests/integration/`.
- Logistics Supervisor (farm, accountant, shipper, helpdesk): health in `tests/integration/`, prompt flows in `tests/integration/llm/`.
- Supply Chain Commitment (Buyer, three suppliers, Logistics): health in `tests/integration/`, baseline runs against the real model in `tests/integration/llm/`. L9 cases are added with the L9 protocols.
- Agentic Workflows API (unit), subprocess uvicorn/SSE live tests (`tests/integration/live/`).
- Agent process orchestration, startup readiness gating, and HTTP supervisor APIs.

## Directory layout

| Directory | Purpose |
|-----------|---------|
| `tests/unit/` | Mocks only |
| `tests/integration/` | Docker-compose session; no live webserver; no LLM |
| `tests/integration/live/` | Subprocess uvicorn/A2A HTTP; no LLM |
| `tests/integration/llm/` | Docker + LLM credentials (needs `.env`), the suggested prompt tests |
| `tests/prompt_cases/` | Expectations of each suggested prompt, one `<prompt id>.json` per prompt, and `PENDING.txt` |
| `tests/recordings/` | Recorded real model samples of each suggested prompt, one `<prompt id>.json` per prompt |
| `tests/integration/helpers/` | Docker/process helpers (not collected as tests) |

<!-- alphabetize-exempt: directories follow the test-tree hierarchy (parent before children) -->

Key files:

- Session / infra fixtures: [`tests/integration/conftest.py`](integration/conftest.py)
- Docker Compose helpers: [`tests/integration/helpers/docker_helpers.py`](integration/helpers/docker_helpers.py)
- Subprocess runner: [`tests/integration/helpers/process_helper.py`](integration/helpers/process_helper.py)
- Auction docker-only tests: [`tests/integration/test_auction.py`](integration/test_auction.py)
- Auction LLM flows (parametrized SLIM + NATS): [`tests/integration/llm/test_auction_flows.py`](integration/llm/test_auction_flows.py)
- Logistics health (SLIM): [`tests/integration/test_logistics_supervisor.py`](integration/test_logistics_supervisor.py)
- Logistics LLM flows: [`tests/integration/llm/test_logistics_supervisor_flows.py`](integration/llm/test_logistics_supervisor_flows.py)
- Supply Chain Commitment health (SLIM): [`tests/integration/test_supply_chain_health.py`](integration/test_supply_chain_health.py)
- Supply Chain Commitment LLM flows: [`tests/integration/llm/test_supply_chain_flows.py`](integration/llm/test_supply_chain_flows.py)
- Uvicorn/SSE helpers: [`tests/helpers/agentic_uvicorn_helpers.py`](helpers/agentic_uvicorn_helpers.py)
- Live workflow-instance pipeline: [`tests/integration/live/test_workflow_instance_live_pipeline.py`](integration/live/test_workflow_instance_live_pipeline.py)

## Execution prerequisites

1. Install dependencies (lungo package root):

```bash
uv sync --extra dev
```

   The `dev` extra is required: it installs `httpx2`, without which starlette's
   `TestClient` raises a deprecation warning that pytest turns into an error
   (`filterwarnings = ["error"]`). Plain `uv run pytest` keeps the extra once this
   step has run; in a fresh environment, skip the step by passing it explicitly
   (`uv run --extra dev pytest ...`).

2. For LLM tests only, configure environment:

```bash
cp coffeeAGNTCY/coffee_agents/lungo/.env.example .env
# Set LLM settings required by agents
```

3. Integration and LLM suites require Docker. They run `docker compose`, which builds the images with the pinned versions from the Dockerfiles, so no version setup is needed.

## Running tests

From the lungo package root:

```bash
uv run pytest -q
```

Run a subset by directory:

```bash
uv run pytest tests --ignore=tests/integration/llm -q
uv run pytest tests/integration/llm -q   # needs LLM settings in .env
```

LLM proxy chat smoke test: `tests/integration/llm/test_pattern_chat_proxy.py` (skipped unless `LITELLM_PROXY_*` env vars are set).

### Targeted runs

Docker-only auction tests:

```bash
uv run pytest tests/integration/test_auction.py -q
```

LLM auction flows (both transports):

```bash
uv run pytest tests/integration/llm/test_auction_flows.py -q
```

Single LLM auction case (Brazil inventory):

```bash
uv run pytest tests/integration/llm/test_auction_flows.py::TestAuctionFlows::test_auction_brazil_inventory -q
```

Logistics docker health:

```bash
uv run pytest tests/integration/test_logistics_supervisor.py -q
```

Logistics agent roles:

```bash
uv run pytest tests/integration/test_logistics_farm.py tests/integration/test_logistics_accountant.py tests/integration/test_logistics_shipper.py tests/integration/test_logistics_helpdesk.py -q
```

Supply Chain Commitment health, and one baseline run per case:

```bash
uv run pytest tests/integration/test_supply_chain_health.py -q
uv run pytest tests/integration/llm/test_supply_chain_flows.py -q
```

The flow test sends about 20 to 40 calls per run to the configured model and
never asserts PASS: a baseline run may fail silently, which is the finding. It
asserts a record, a verdict, and that every step's addressees replied exactly
once. The Buyer runs in-process with L9 off and writes its run files to a
temporary directory, so `runs/supply_chain/` is untouched.

The grading is deterministic and covered by unit tests with hand-built records
(`tests/unit/supply_chain/test_checker.py`). The model runs are not, which is why
the flow test never asserts a verdict. How the checker decides is in
[How a run is judged to have failed](../docs/supply_chain_commitment.md#how-a-run-is-judged-to-have-failed).

The session fixture runs `docker compose down -v --remove-orphans` for the
compose project when pytest starts and again when it exits, including on
`--collect-only`, and force-removes the `lungo-slim`, `lungo-nats`,
`lungo-otel-collector`, `lungo-clickhouse-server` and `grafana-lungo`
containers by name. The suite is not safe to run where a development stack
or its data must be kept: a different `COMPOSE_PROJECT_NAME` does not
protect it, and under the default project name `down -v` deletes the stack's
volumes, including `zot-storage` and the Directory's Postgres data. Use a
clean, disposable Docker environment until the
`isolate-lungo-integration-tests` OpenSpec change is implemented.

Live uvicorn/SSE:

```bash
uv run pytest tests/integration/live -q
```

Run only NATS parametrized LLM cases:

```bash
uv run pytest tests/integration/llm/test_auction_flows.py -k NATS -q
```

## Real-model tests and the `llm` marker

Tests that need real model credentials carry the `llm` marker, and CI runs `-m "not llm"`. The pytest plugin of [`llm_testkit`](../../llm_testkit/README.md) chooses the fake or the real model once per session and prints the choice in the pytest header (`llm backend: ...`). Set `LLM_TEST_BACKEND=fake` or `LLM_TEST_BACKEND=real` to override it. See the rule [`suggested-prompt-tests`](../../../../.agents/rules/quality/suggested-prompt-tests.md).

## Suggested prompt tests

`tests/integration/llm/test_suggested_prompts.py` reads every prompt a supervisor serves (`agents/supervisors/*/suggested_prompts.json`, never a copy) and sends the ones that have a case file through the supervisor and the agents it needs. The harness is `tests/integration/_prompt_support.py`.

A case file `tests/prompt_cases/<prompt id>.json` holds:

| Key | Meaning |
|-----|---------|
| `agents` | The agents to start for this prompt, as named in `AGENTS` of `tests/integration/conftest.py` (required) |
| `after` | Ids of the prompts to send first, in order, for a sequence such as the recruiter's `seq:1..5` |
| `statuses` | HTTP statuses that are expected outcomes, default `[200]`; a refused order answers 500 and its `detail` is the answer the case checks |
| `required_terms`, `forbidden_terms` | Terms every answer must, or must not, contain |
| `required_patterns` | Regular expressions that must each match, for example an amount with a unit |
| `similarity_references`, `min_similarity` | Reference answers and the similarity floor |

<!-- alphabetize-exempt: keys follow the order of a case file: what to run, then what to check -->

Served prompts whose case does not exist yet are listed in `tests/prompt_cases/PENDING.txt`. The coverage test `tests/unit/prompts/test_suggested_prompt_coverage.py` keeps that list exact: a served prompt must have a case and a recording of 100 samples, or be listed there, and the commit that adds a case removes its id. Record and calibrate a prompt with `task llm:record -- lungo <prompt id>` and `task llm:calibrate -- lungo <prompt id>`, and set `min_similarity` to the suggested floor, as described in the corto [tests README](../../corto/tests/README.md). Which model a run uses is decided by [`llm_testkit`](../../llm_testkit/README.md).

### Supply chain prompts

The four supply chain prompts stream a negotiation of the buyer with two suppliers and a logistics agent on `/agent/prompt/stream`, and carry a `case` and a `configuration`. They never assert PASS: a baseline run may fail, even silently, and that is the finding. A sample is good when the run is complete and well formed (the selected case is the one asked for, one record and one verdict, every addressee replied once, the run ends with `RUN_END`), and its answer is a one line summary of the verdict (`verdict: FAIL | codes: ... | silent: yes | kind produced: yes`) that the case checks with a pattern. The designed failure is produced in only about 54 to 83 percent of the runs, so a case cannot require it. One sample takes about 25 to 60 seconds, a prompt about 45 to 100 minutes for 100 samples.

### Recruiter prompts

The six recruiter prompts need more than agents: the AGNTCY directory (postgres, zot, `dir-api-server`) with the farm records published by `scripts/push_oasf_records.sh`, and the `recruiter` service, which runs in Docker because it needs the `dirctl` and `dir-mcp` binaries of its image. The `recruiter_stack` fixture of `tests/integration/conftest.py` starts all of it for a recruiter prompt and removes it afterwards, and the `recruiter_supervisor_client` fixture wraps the lungo recruiter supervisor in-process. Needs on the host: Docker, `dirctl` and `jq` on PATH, and network access for the OASF schema (`schema.oasf.outshift.com`).

- The stack runs under its own compose project (`lungo-rt-<hash of the clone path>`) with the fixed container names of the base file reset by `tests/integration/docker-compose.recruiter-tests.yaml`, so it never touches the volumes of the default `lungo` project (a stack you run by hand) or of another clone.
- The recruiter service reaches the model through the recording proxy at `host.docker.internal`. Set `LLM_PROXY_BIND_HOST=0.0.0.0` when recording a recruiter prompt. The proxy then requires a random per-session key, so it never forwards for another client.
- The prompts `seq:1..5` share a conversation, so each sample uses its own `session_id` and a case lists the earlier prompts in `after`. **Record a sequence in one run, through its last prompt** (`task llm:record -- lungo lungo-recruiter-recruiter_prompts-4-147e93ce`): that run records every step and writes one recording per prompt. Recording a middle prompt alone is skipped with a message, because it would make the recordings of the later steps stale. The skill search prompt is independent and recorded on its own.
\n## Version overrides

CoffeeAGNTCY serves as a reference environment for multiple integrated components. To support continuous compatibility testing and faster integration validation, we've added functionality that allows remote triggering of CI pipelines with version overrides.

The reusable test workflow [`test.yaml`](../../../../.github/workflows/test.yaml) accepts three optional multiline inputs to test new dependency or container image versions **without changing the repo**:

- `pip_overrides` (exact PEP 508 specs, one per line)
- `pip_constraints` (constraint lines)
- `docker_overrides` (service=image[:tag] mappings applied to the demo docker-compose)

A line applies to every demo that declares the service (compose) or package (`pyproject.toml`). Prefix a line with `<project>:` (`corto`, `lungo`, `recruiter`) to apply it to one demo only, for example when demos are on different SLIM major versions.

Minimal invocation pattern:

```yaml
name: Custom Integration
on:
  workflow_dispatch: {}
jobs:
  integration:
    uses: agntcy/coffeeAgntcy/.github/workflows/test.yaml@<ref>
    with:
      pip_overrides: |
        httpx==0.27.2
      pip_constraints: |
        grpcio<1.65
      docker_overrides: |
        lungo:slim=ghcr.io/agntcy/slim:3.4.6
```
