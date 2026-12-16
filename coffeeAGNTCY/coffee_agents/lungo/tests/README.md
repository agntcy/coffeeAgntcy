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
- Logistics health (SLIM): [`tests/integration/test_logistics_supervisor.py`](integration/test_logistics_supervisor.py)
- Supply Chain Commitment health (SLIM): [`tests/integration/test_supply_chain_health.py`](integration/test_supply_chain_health.py)
- Prompt tests of every group (suggested prompts and the prompts that cases own; recorded or real): [`tests/integration/llm/test_suggested_prompts.py`](integration/llm/test_suggested_prompts.py)
- Weather failure with the fallback off (model stubbed): [`tests/integration/llm/test_weather_strict_mode.py`](integration/llm/test_weather_strict_mode.py)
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

The chat of a workflow pattern against the model proxy is the case `tests/prompt_cases/lungo-patterns-case-feedback-loop-chat.json` of the prompt tests: it replays its recording, or uses the real model when `.env` has credentials.

### Targeted runs

Docker-only auction tests:

```bash
uv run pytest tests/integration/test_auction.py -q
```

Prompt tests of the auction group (both transports; the fake model unless `.env` has credentials):

```bash
uv run pytest tests/integration/llm/test_suggested_prompts.py -k auction -q
```

A single case (Brazil inventory):

```bash
uv run pytest tests/integration/llm/test_suggested_prompts.py -k "case-inventory-brazil and SLIM" -q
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
uv run pytest tests/integration/llm/test_suggested_prompts.py -k supply_chain -q
```

The flow tests send about 20 to 40 calls per run to the configured model and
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

Run only the NATS prompt tests:

```bash
uv run pytest tests/integration/llm/test_suggested_prompts.py -k NATS -q
```

## Real-model tests and the `llm` marker

Tests that need real model credentials carry the `llm` marker, and CI runs `-m "not llm"`. The pytest plugin of [`llm_testkit`](../../llm_testkit/README.md) chooses the fake or the real model once per session and prints the choice in the pytest header (`llm backend: ...`). Set `LLM_TEST_BACKEND=fake` or `LLM_TEST_BACKEND=real` to override it. See the rule [`suggested-prompt-tests`](../../../../.agents/rules/quality/suggested-prompt-tests.md).

## UI tests and CI

The browser (Playwright) tests of the page live in [`frontend/tests/ui`](../frontend/tests/ui) and choose the model like the tests above: `task test:ui -- lungo --group <group> --backend fake` replays the recordings, `--backend real --env-file <file>` calls the real model (see the skill [`running-ui-tests`](../../../../.agents/skills/repo-tooling/running-ui-tests/SKILL.md)).

CI runs everything that needs no secret: the unit and integration tests and the prompt tests of this project against the fake proxy (`-m "not llm"`, `LLM_TEST_BACKEND=fake`, workflow `test.yaml`), the `llm_testkit` unit tests, and the UI tests of each page against the fake proxy (workflow `fe-ci.yaml`), on pull requests, on pushes to main and on tag pushes. Only the real-model runs and the recording (`task llm:record`) stay out of CI.

## Chart tests on kind

The Helm charts of the services are tested in a real [kind](https://kind.sigs.k8s.io) cluster, one cluster per group of services (`auction`, `logistics`, `observability`, `recruiter`, `supply-chain`, and `full` for all of them), with the replay proxy of `llm_testkit` as the model. `task kind:test -- --role auction` builds the images of the group, installs its charts, waits and asks the supervisor its first suggested prompt; `--keep` leaves the cluster up and `--remove-images` frees the host disk. `task test:ui -- lungo --cluster auction` then runs the Playwright suite of that page against the services in the cluster. The scripts, the roles and the findings behind them are in the skill [`testing-charts-on-kind`](../../../../.agents/skills/repo-tooling/testing-charts-on-kind/SKILL.md); CI runs one job per group (workflow `kind-tests.yaml`).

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
| `prompt`, `group` | Together: the case owns its prompt, which no supervisor serves as a suggestion (an order that is refused, a stream, a stubbed failure). Its id is the file name, `lungo-<group>-case-<what>` |
| `endpoint` | The endpoint to send to instead of the group's default, for a stream such as `/agent/prompt/stream`; the answer is the chunks joined |
| `markers` | The stubs the agents start with, as marker and argument: `{"open_meteo_stub": "error", "use_weather_fallback": "true"}` for a failing weather service |
| `options` | What the runner of the group reads: `min_chunks` and `answer` (`last`) of a stream, `pattern` of a pattern chat |
| `variants` | Other ways to send the same prompt, `{name: {"endpoint", "options", "recorded"}}`: a stream. A test is added per variant, for each transport; it replays the recording of the case unless it says `"recorded": true` |

<!-- alphabetize-exempt: keys follow the order of a case file: what to run, then what to check -->

A served prompt whose designed outcome the text does not show (a refusal on an order that reads like any other, a stock query phrased as an order, a scenario built so the agents can fail) states it in an `expected_outcome` of its entry in `suggested_prompts.json`: `{"kind": "refusal" | "answer_only" | "designed_failure", "text": "<one sentence>"}`. The UI shows it in the dropdown item and never sends it. `tests/unit/prompts/test_expected_outcomes.py` lists the prompts that must state one, and the `llm_testkit` loader rejects a malformed one.

Served prompts whose case does not exist yet are listed in `tests/prompt_cases/PENDING.txt`. The coverage test `tests/unit/prompts/test_suggested_prompt_coverage.py` keeps that list exact: a served prompt must have a case and a recording of 100 samples, or be listed there, and the commit that adds a case removes its id. Record and calibrate a prompt with `task llm:record -- lungo <prompt id>` and `task llm:calibrate -- lungo <prompt id>`, and set `min_similarity` to the suggested floor, as described in the corto [tests README](../../corto/tests/README.md). Which model a run uses is decided by [`llm_testkit`](../../llm_testkit/README.md).

A prompt that fails on the real model is tried once more (`LLM_SAMPLE_RETRIES`, default 1; the failed attempt is not recorded) and the run fails when more than 10 percent of the samples needed a retry (`LLM_MAX_RETRY_RATE`) or one fails both attempts. See the [`llm_testkit`](../../llm_testkit/README.md) README.

The Vietnam farm agent keeps one shared conversation for every request by default. The prompt tests start it with `VIETNAM_FARM_SESSION_PER_REQUEST=true` (the `AGENTS` entry in `tests/integration/conftest.py`), so each request has its own session and looks the same whatever was asked before. Without it the requests of a recording would carry the answers of earlier samples as history, and the UI run, whose agents live for the whole run, could not replay them.

The recruiter supervisor gives a prompt that names no session the shared `default_session`. The UI serve run starts it with `RECRUITER_SESSION_WHEN_MISSING=new`, so each page load is its own conversation, as each sample is in the backend tests; the steps of one sequence still share the session that the first reply returns.

### Prompts that cases own

The older flow tests of the backend are folded into the same cases, keeping what they asserted:

- Near-duplicates of a suggested prompt are merged into it, with no case of their own: the inventory per farm into `buyer-2` to `buyer-4`, the Brazil and Colombia orders into `purchaser-1` and `purchaser-0`, the all-farms yield and the logistics order (same text) into `buyer-0` and `logistics-0`.
- The streaming endpoints are **variants** of the suggested prompt (`variants` in its case file): `buyer-0-...-SLIM-stream` sends the prompt to `/agent/prompt/stream` and checks the chunks. The auction stream asks the model exactly what the batch endpoint asks, so a variant replays the recording of its case and is never recorded. The logistics stream asks it something else, so its variant says `"recorded": true` and has a recording of its own, `<prompt id>-stream`.
- What no suggested prompt covers is a case that owns its prompt (`prompt` and `group`), with the id of its file: `lungo-auction-case-order-vietnam`, `lungo-auction-case-not-a-coffee-question`, `lungo-auction-case-weather-fallback` (a failing weather service with the fallback on) and `lungo-patterns-case-feedback-loop-chat`. The `patterns` group needs no agent: the agentic workflows API runs as a process of its own (`pattern_chat_client`) and streams the answer of a pattern.

Like every case they replay their recording of 100 samples, or run against the real model. The one test that stubs the model, `test_weather_strict_mode.py`, has no recording and stays a plain test.

### Supply chain prompts

The four supply chain prompts stream a negotiation of the buyer with two suppliers and a logistics agent on `/agent/prompt/stream`, and carry a `case` and a `configuration`. They never assert PASS: a baseline run may fail, even silently, and that is the finding. A sample is good when the run is complete and well formed (the selected case is the one asked for, one record and one verdict, every addressee replied once, the run ends with `RUN_END`), and its answer is a one line summary of the verdict (`verdict: FAIL | codes: ... | silent: yes | kind produced: yes`) that the case checks with a pattern. The designed failure is produced in only about 54 to 83 percent of the runs, so a case cannot require it. One sample takes about 25 to 60 seconds, a prompt about 45 to 100 minutes for 100 samples.

### Recruiter prompts

The six recruiter prompts need more than agents: the AGNTCY directory (postgres, zot, `dir-api-server`) with the farm records published by `scripts/push_oasf_records.sh`, and the `recruiter` service, which runs in Docker because it needs the `dirctl` and `dir-mcp` binaries of its image. The `recruiter_stack` fixture of `tests/integration/conftest.py` starts all of it for a recruiter prompt and removes it afterwards, and the `recruiter_supervisor_client` fixture wraps the lungo recruiter supervisor in-process. Needs on the host: Docker, `dirctl` and `jq` on PATH, and network access for the OASF schema (`schema.oasf.outshift.com`).

- The stack runs under its own compose project (`lungo-rt-<hash of the clone path>`) with the fixed container names of the base file reset by `tests/integration/docker-compose.recruiter-tests.yaml`, so it never touches the volumes of the default `lungo` project (a stack you run by hand) or of another clone.
- The recruiter service reaches the model through the recording proxy at `host.docker.internal`. `tests/conftest.py` binds the proxy to `0.0.0.0` unless `LLM_PROXY_BIND_HOST` is set, so the container can reach it, for replay and for recording alike. The proxy requires a random per-session key, so it never answers or forwards for another client.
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
