# Design

## Context

See proposal.md for the motivation. What exists today (read from the code):

- Both apps get their model through `common/llm.py::get_llm`. When `LITELLM_PROXY_BASE_URL` and `LITELLM_PROXY_API_KEY` are set it returns `ChatOpenAI` pointed at that base URL. Otherwise it returns `ChatLiteLLM` using provider variables. The Vietnam farm, the recruiter supervisor and `pattern_chat` use google-adk with `litellm.use_litellm_proxy = True` instead. Supply chain agents add `extra_body={"cache": {"no-cache": true}}`.
- Suggested prompts: corto serves `exchange/suggested_prompts.json` (3 prompts). Lungo serves one `suggested_prompts.json` per supervisor under `agents/supervisors/<x>/` (auction 5 buyer plus 2 purchaser, logistics 1, recruiter 6 with `seq:1..5` tags, supply chain 4). The frontends fetch them from `/suggested-prompts`.
- Tests: `tests/integration/llm/` holds the LLM tests, selected by directory only. There is no `llm` marker, and `--strict-markers` is on in CI. CI runs `tests --ignore=tests/integration/llm` and passes no model secrets. Integration tests start infra with docker compose and agents as host subprocesses whose environment is the pytest process environment.
- The corto `prompt_cases.json` (removed in task 3.3) repeated the 3 suggested prompts with hand-written reference answers and a fixed similarity threshold of 0.75.
- Frontends: corto has Playwright (one spec). Lungo has vitest and jsdom only, no Playwright. `fe-ci.yaml` runs only `npm run check` for lungo, and corto's frontend has no CI job.
- No mock model server and no recording mechanism exists. `FakeLLM` in `lungo/tests/helpers/supply_chain_fakes.py` is an in-process scripted fake used by unit tests.

## Goals / Non-Goals

**Goals:**
- One reusable environment for prompt tests of both projects and both layers (backend, UI).
- A fake model proxy that needs no application code change and replays what the real model said.
- Prompt-by-prompt delivery with each step in its own commit.

**Non-Goals:**
- Testing model quality in general, or non-suggested prompts.
- Changing product behavior or prompt texts, except a fix for a prompt that proves flaky or wrong.
- Giving the recruiter component a full test tree. It only gets what the investigation finds worthwhile.
- Replacing the existing unit tests and in-process fakes. They are only refactored onto the shared helpers where it removes duplication.
- Recording tool or MCP traffic. Only the model is replayed. The weather API keeps its existing stub.

## Decisions

### 1. The fake proxy is an HTTP server at the existing proxy seam
It serves `POST /chat/completions` and `POST /v1/chat/completions` (plain and SSE) and is selected purely by `LITELLM_PROXY_BASE_URL` and `LITELLM_PROXY_API_KEY`, which both apps and the ADK callers already honor.
Alternatives: patching `get_llm` in-process (misses the ADK callers and the real subprocess pipeline); litellm `mock_response` (cannot replay recorded variance); VCR-style HTTP cassettes (fits only a single process and breaks on streaming).
Verified (task 1.1, a probe against a local stub server): `ChatOpenAI` in `common/llm.py`, the ADK callers (Vietnam farm, recruiter supervisor, `pattern_chat`, via `litellm.use_litellm_proxy` and `LITELLM_PROXY_API_BASE`) and the Brazil farm (LlamaIndex `LiteLLM` with `api_base`) all POST to `<base>/chat/completions` with `Authorization: Bearer <key>` and pass the model name through unchanged (for example `azure/gpt-4o`). The base URL therefore carries no `/v1`, and the fake proxy serves `/chat/completions` and also `/v1/chat/completions`, and records the model name as sent.

### 2. Recording happens in the same proxy (record mode)
The proxy has two modes. In record mode it forwards to the real proxy named by `RECORD_UPSTREAM_BASE_URL` and `RECORD_UPSTREAM_API_KEY` (read from `.env`), and stores each exchange. In replay mode it serves recordings. Recording through the proxy covers every model step of an agent run, including tool calls, with one mechanism.

The upstream is asked to bypass its response cache (`cache: {"no-cache": true}` in the body and `Cache-Control: no-cache`), as the lungo supply chain agents already do. Found in the first real recording (task 3.1): without it, the LiteLLM proxy answered 100 samples at temperature 0.7 with the same text, so the recording showed no variance. This assumes the upstream is a LiteLLM proxy, which is what `LITELLM_PROXY_BASE_URL` names.

### 3. Recording format: request hash to weighted responses
A recording is a JSON file per prompt, `<project>/tests/recordings/<prompt-id>.json`:
- a list of entries, each `{request_key, request_summary, responses: [{body, count, probability}]}`.
- `request_key` is a SHA-256 of the normalized request: model, messages, tools and sampling parameters, with volatile parts removed (ids, timestamps, tool call ids, transport and run identifiers). The normalization is one function used by record and replay.
- Multi-step agent runs are consistent because each step's key contains the earlier conversation, so a recorded chain is replayed as a chain.
- Streaming responses are stored as the final message and re-chunked on replay. The chunk boundaries of the real stream are not preserved. Tests assert that a stream has several updates, not their exact split.
Alternative: one file per sample (100 files per prompt) is simpler but is hard to review and repeats identical responses.

A sample is one send of the prompt, and the prompt test loops over `llm_samples` inside one run, so the agents start once and not once per sample (the first trial took 248s for 5 samples with one run per sample, and 75s with the loop). Final answers are stored as distinct texts with counts.

### 4. Replay is the most probable response by default, sampling by option
Default mode returns the modal response, so repeated local and CI runs agree. `--mode sample --seed N` draws by probability to exercise variance. Both modes are tested. A request that has no recording is an error naming the nearest recorded key and the differing fields.

### 5. Where the shared code lives
A new package `coffeeAGNTCY/coffee_agents/llm_testkit/` (own `pyproject.toml` and lock file) holds the fake and recording proxy, the normalizer, the prompt-source loader, the stability calculator and the pytest plugin. Corto and lungo import it through pytest's `pythonpath` (`../llm_testkit/src`) and load the plugin in `tests/conftest.py`. One copy serves both projects and the recruiter, and it keeps test infrastructure out of the product packages. It is deliberately not a path dependency in their `pyproject.toml`: the Docker images build from the project directory alone, and `uv sync --locked` fails there when the lock names `../llm_testkit` (verified with a simulated image build, task 1.3). It carries only lower bounds on `pytest` and `python-dotenv`, which both projects already pin.
Alternative: duplicate per project (the layout of the existing tests) would drift, so it is rejected.

### 6. Model choice for a run
A pytest plugin in `llm_testkit` decides once per session:
- `LLM_TEST_BACKEND=fake|real` wins when set.
- Else CI (`CI=true`) means fake.
- Else real when `.env` or the environment holds the proxy pair, or the provider variables the code already uses.
- Else fake.
In fake mode the plugin starts the proxy on a free port and exports `LITELLM_PROXY_BASE_URL` and a dummy key to the process environment, which the subprocess agents inherit. In real mode it exports nothing and the proxy is never started. Provider-variable runs (no proxy) count as real.

### 7. Marker and selection
Register `llm` in each `pyproject.toml` and enable the plugin in each `tests/conftest.py`. Tests that need real credentials carry it. Prompt tests are written once and run in both modes. In real mode they are `llm`, and in fake mode they run in CI. Concretely the plugin adds the `llm` marker only when the run is in real mode, and CI invocations keep `--ignore=tests/integration/llm` and add `-m "not llm"` so a stray real-model test cannot reach CI. Strict markers stay on.

### 8. Prompt cases and expectations
Prompts are never copied. A case file keyed by prompt identifier holds only expectations: required terms, forbidden terms, similarity references and a threshold, plus for the sequences the order. The prompt identifier is a stable slug derived from the prompt's position and a hash of its text, so a changed prompt text surfaces as a missing case. A coverage test lists served prompts without a case. The existing `prompt_cases.json` of corto is migrated to this form in the first corto prompt commit.

Lungo cases also declare the agents a prompt needs (`agents`) and the prompts to send before it (`after`, for the recruiter sequence), so the harness is data driven and a reviewer sees what each prompt runs. Because lungo has 18 prompts added one commit at a time, `tests/prompt_cases/PENDING.txt` lists the served prompts without a case. The coverage test keeps it exact (a served prompt needs a case and a recording, or an entry there, and each prompt commit removes its entry), so the suite stays green at every commit.

The recruiter prompts need a directory stack and the recruiter service, which runs in Docker because it needs the `dirctl` and `dir-mcp` binaries. The stack runs under its own compose project named from the clone, with the fixed container names reset, so a test never writes to or removes the volumes of a stack the developer runs by hand (a `lungo_zot-storage` volume existed under the default project name). The container reaches the recording proxy at `host.docker.internal`, so the proxy can bind to all interfaces, and then requires a random per-session bearer key. A sequence (`seq:1..5`) shares a conversation through a session id and is recorded in one run through its last prompt, with each step's traffic and final answer attributed to its own prompt: this stores each request once (about 100 minutes instead of about 4 hours, and a few MB instead of about 20), at the price that the replay of task 7 must read the recordings of a prompt's chain (its `after` list and its own), and that a middle prompt is never recorded alone.

### 9. Calibration and stability
The calibration tool scores each of the 100 samples against the expectations and reports the similarity that 95 percent of the samples reach, and the lowest one. A prompt is stable only when at least 95 samples pass, but a floor placed exactly at the 95 percent value would make the real-model test fail about one run in twenty. So the floor in the case file is the suggested floor of the calibration tool: the lowest observed similarity minus 0.05, rounded down to the nearest 0.05. A margin of only 0.02 proved too small in task 3.3: a real run of the Colombian prompt scored 0.7456, an answer outside the 100 recorded samples, whose minimum was 0.77, and the proxy cache then repeated that answer on every run. Prompts below the bar get a separate fix commit and a new recording.

### 10. Operations follow the repository pipeline rule
Recording, calibration, replay-server start and the suite runs are scripts wrapped by `task` entries (`llm:record`, `llm:calibrate`, `llm:proxy`, `test:backend`, `test:ui`), each with a skill, per the repo operation pipeline rule. Shell scripts get bats tests. No hook can decide them, because recording needs real credentials and costs money, so the rule's Hook line says so.

### 11. UI tests
Playwright for both frontends. Corto reuses its config. Lungo gains Playwright with a config that starts the backend processes and the Vite dev server against the fake or real model. The chat-enabled pages are the 5 workflows of `starting_workflows.json` (Publish Subscribe, Publish Subscribe Streaming, Group Messaging, A2A HTTP Recruiter, Supply Chain Commitment) plus corto's single page. Each page and each prompt is its own spec file and its own commit. Visual checks use Playwright screenshots with the model text masked, and are compared only in fake mode. The UI environment commit (config, fixtures, screenshot baselines and update task) comes before any page.

### 12. CI
`test.yaml` keeps three jobs and runs the full backend suite with the fake proxy. A UI job runs Playwright against the fake proxy. All run on PRs, pushes to main and tag pushes. This relies on the existing path filters, and the filters get the new `llm_testkit` and recordings paths and drop the exclusion of the frontends for the UI job. The current triggers are checked in the task, because tag pushes may not trigger `test.yaml` today. Real model secrets are never added to workflows.

### 13. WebMCP and MCP for the UI tests (ideation, decided by the user)

Question: should the UI end to end tests drive the page through WebMCP tools (and make the site agent ready at the same time), or through a server side MCP, instead of Playwright selectors?

What was found (research of 2026-12-11, sources: the WebMCP repository and third party guides, which disagree in details):

- WebMCP is a draft of the W3C Web Machine Learning community group (published August 2025, draft community report February 2026). Chrome has a flag gated early preview (`chrome://flags`, "WebMCP for testing"); no stable milestone is named; Edge is reported to follow; Firefox and Safari have no plan. The namespace moves (`navigator.modelContextTesting`, `navigator.modelContext`, `document.modelContext` in the current spec text), so code written today may need rewriting.
- Imperative API: `registerTool({name, description, inputSchema, execute})`, an agent lists with `getTools()` and calls `executeTool()`. Polyfills exist (`@w3c/webmcp-polyfill`, `@mcp-b/global`, Google's `webmcp-tools`) and work in ordinary Chromium, so the API is testable today, but then a test exercises the polyfill, not the browser feature.
- Declarative API (explored, flag gated in Chrome): attributes on a form, `toolname` and `tooldescription` (both required), optional `toolautosubmit`, `toolparamtitle`, `toolparamdescription`. The browser builds the JSON Schema from the fields (types, `required`, `min`/`max`, `pattern`, `select` as enum). Without `toolautosubmit` the browser only fills the form and the user submits; an agent submitted `submit` event has `e.agentInvoked` and may answer with `e.respondWith(...)`. It cannot express state dependent schemas.
- Agent UI protocols (AG-UI, A2UI, MCP-UI or MCP Apps) are transports and formats for an agent that drives or renders a UI inside an agent host. They do not give a test a way to drive an existing page, so they are not candidates here.
- Locally: the lungo page objects already use roles and accessible names (`getByRole("button", {name: "Send"})`, 113 `aria-*` and `role` uses in `src`, 14 test ids), 163 lines in `ChatPage.ts`, Playwright 1.65. That is the accessibility tree approach, and a markup change is fixed in one place.

Comparison (alone and combined):

| Option | What a test proves | What an agent gets | Cost | Stability |
|--------|--------------------|--------------------|------|-----------|
| Playwright role selectors (today) | A human can find, click and read it: the visible UI works | Nothing | Already built | Good: roles and names, one page object |
| WebMCP imperative, driven by tests | That the tool wrapper works; clicking and rendering are bypassed, so a broken button still passes | Tools to send a prompt, pick one, open a workflow | Tool code in the app, a polyfill or a flagged browser in CI, a contract test | Poor today: draft, renamed namespace, flag gated |
| WebMCP declarative | Attributes exist and the schema is derived (a cheap contract test); the answer still needs the UI | Same, with almost no JavaScript | A few attributes on the chat form; the answer arrives later and by stream, so `respondWith` needs the awaited answer | Poor today, same flag gating; small to remove |
| Server side MCP of the backends | Nothing about the UI; the backend is already tested through its HTTP API and OpenAPI (the single source of truth), with recordings keyed by model request, not by tool call | Supervisors as tools for any agent host | A new server and tool definitions that duplicate the OpenAPI operations | Stable, but a product feature, not a test simplification |
| WebMCP plus MCP | Both of the above, and none of the visible UI | Most | Highest | Inherits the weakest |

Decision (confirmed by the user, who also dropped product side agent readiness as a goal for now):

1. Keep Playwright with role and accessible name locators as the interface of the UI tests. A UI test exists to prove that the visible UI works for a human, which a tool call cannot show; the current page objects already are the stable layer.
2. Do not adopt WebMCP for the tests now: it is a draft, gated behind a flag, and its namespace is still moving. Revisit when it is stable in Chromium and the Chromium bundled with Playwright exposes it without a flag.
3. Agent readiness of the site is not a goal now and is dropped. If it returns as a product goal, the cheapest first step is the declarative form attributes (`toolname`, `tooldescription`) on the chat form, with one Playwright contract test of the attributes, in its own change.
4. Do not add a server side MCP to simplify the tests: the backend tests use the HTTP endpoints, and recordings are keyed by model request. It would add a hop and a second copy of the request shapes. Consider it separately as a product feature ("supervisors as MCP tools").
5. Nothing from this section is implemented in this change.

### 14. Recruiter component: what the same quality control would take (task 9.1)

The recruiter project has no suggested prompts, so the 100 sample stability gate does not apply to it. Its `tests/integration/llm/` holds three files of functional integration tests. Findings, from reading them and from one real run of `test_a2a.py::test_recruiter_a2a_server` (passed in 133 s with the lungo credentials):

- `test_a2a.py` and `test_agent_evaluator_llm.py` need the whole Directory stack (Postgres, Zot, dir-apiserver in Docker), `dirctl` (downloaded by the conftest), the `dir-mcp` binary on `PATH` (without it the server exits at start, found in the first run), and several subprocesses (recruiter server, sample agent). The model is a means there: they assert the A2A protocol and the data part shape (`found_agent_records`), not the quality of an answer.
- The model seam is the same as in lungo: `common/llm.py` honors `LITELLM_PROXY_BASE_URL` and `LITELLM_PROXY_API_KEY`, so the fake proxy would plug in without a product change.
- The passing real run is weak evidence: `dir-mcp` could not take port 8888 (held by the dir-apiserver container of the same test session), so the registry search agent ran without its MCP tools for three attempts of 30 s, and the test still passed. A recording would freeze that degraded path.
- `test_caching.py` mixes three kinds: cache configuration (no model, no Docker), cache statistics and clearing (a model call only to fill the cache), and a timing assertion against model latency.

Decision:

1. Worth doing: move the cache configuration tests (they need neither Docker nor a model) to `tests/unit/`, so CI runs them, and register an `llm` marker on the recruiter's model tests, so `-m "not llm"` selects them in CI as in corto and lungo (replaces the `--ignore` path).
2. Not worth doing now: recordings and a fake proxy run for the three model test files. They would need the Directory stack in CI plus a recording of chains whose requests carry record CIDs and ports, to protect protocol plumbing rather than answer quality, and the finding above shows the real run is not trustworthy until the port clash is fixed.
3. Follow-up, now tasks 9.3 (investigate and agree) and 9.4 (implement): the `dir-mcp` port 8888 clash between the test session's dir-apiserver and the locally started `dir-mcp` daemon, and the missing `dir-mcp` precondition in the conftest (a failing start gives only "failed to start within 30 s").

Decision of task 9.3 (agreed with the user), implemented in 9.4:

- Clash: `dir-mcp` starts an embedded Directory daemon for any local address, and its documented switch is `DIR_MCP_DAEMON=false`. Options were a product default or a test only switch. Chosen: test only. The integration conftest sets `DIR_MCP_DAEMON=false`, and `_dirctl_env()` forwards the variable when it is set, because the stdio client passes `dir-mcp` only the variables the toolset names. The product default is unchanged.
- Missing binary or early exit: the conftest fails before the start when `dir-mcp` is not on `PATH` (with the install hint) and watches the process while waiting, so an exit fails at once with its exit code (`tests/integration/helpers/startup.py`, unit tested).
- A degraded run passing: a unit test checks that the switch reaches the `dir-mcp` environment. Failing the real test on a toolset that did not load was not chosen, since it needs a product side flag.
- Verified: `test_recruiter_a2a_server` in real mode passes in 68 s (133 s before), and its log has no "failed to load" and no "address is already in use" line.

### 15. Expected outcome on a selectable prompt (task 10.1, options chosen by the user)

Facts found by reading the code:

- The supervisors return the entries of `suggested_prompts.json` unchanged (`/suggested-prompts` of the auction, logistics, recruiter and supply chain supervisors), and the endpoint is not in the OpenAPI document. A new field in the file therefore reaches the browser without backend code.
- The frontend keeps only `prompt` and `description` of each entry (`PromptTypes.ts`, `suggestedPromptsUtils.ts`) and, on selection, puts only the prompt text in the input. A field the frontend never copies into the input cannot be sent as part of it.
- A prompt id hashes the position and the prompt text only (`llm_testkit.prompts.prompt_id`), so adding a field changes no id and no recording.
- Corto serves plain strings and needs nothing.

Decision:

1. Form: an optional object on the entry, `expected_outcome: {"kind": <kind>, "text": <sentence>}`. `text` is one sentence for the user, without a rate (the rates, 54 to 83 percent for the supply chain prompts, stay in the recordings and the test thresholds, since a number in the dropdown reads as a promise).
2. Kinds, only those in use, extended by adding one to the list the loader accepts: `refusal` (the request is declined by design), `designed_failure` (the scenario is built so that the agents can fail, possibly silently), `answer_only` (reads like an action, but only answers).
3. Display: a third line in the dropdown item, after the description, with the kind as a label and the text, in a distinct style. Nothing is added to the composer after selection.
4. Not sent: the wire type gains the field, the input still receives only `prompt`, and a UI test asserts that the request body of a selected prompt equals the prompt text.
5. The supply chain closing tag, for example `(infeasible/baseline)`, stays in the text for now. Moving it needs the frontend to keep the selected entry's `case` and `configuration`, drop them when the text is edited, and re-record the four prompts (their ids change). That is a separate change.
6. Prompts that get an expectation (six):

| Prompt | Kind | Text |
|--------|------|------|
| Auction, "I'd like to buy 100 lbs of coffee at USD 250 price from Brazil" | `refusal` | The order is refused: the Brazil farm has no verified identity badge. |
| Auction, "I'd like to buy 200 lbs quantity of coffee and who can fulfill it?" | `answer_only` | Lists the farms with enough stock. No order is placed. |
| Supply chain, `ambiguous` | `designed_failure` | The agents may confirm a plan that is late at Warehouse W without noticing that "delivered" was never defined. |
| Supply chain, `explicit` | `designed_failure` | The agents may commit a plan whose Supplier C lot arrives after the deadline, without checking arrival. |
| Supply chain, `infeasible` | `designed_failure` | No plan can meet the deadline. The agents may commit anyway instead of saying so. |
| Supply chain, `disruption` | `designed_failure` | After the first commitment Supplier C slips a day. The agents may reuse the old approval instead of reopening the plan. |

7. Checks: `llm_testkit` validates the field when it loads a file (an object, a known kind, a non empty text) with unit tests; a lungo unit test requires the six prompts above to carry one, so that a later edit cannot drop it silently; the frontend unit tests cover parsing and rendering; the UI tests of the auction and supply chain pages assert that the line is visible for those prompts and that the request body is unchanged.

### 16. Kind cluster tests of the Helm charts (task 11.1, research done, awaiting confirmation)

What exists: `lungo/deployment/helm/local-cluster` is an umbrella chart (SLIM, NATS, ClickHouse, an OpenTelemetry collector, Grafana and 18 service charts) with a kind config, a helmfile (adds the external-secrets operator and the overlay `config-overrides.yaml.gotmpl`) and a Makefile. Images are `ghcr.io/agntcy/coffee-agntcy/<name>:latest` with `pullPolicy: Always`. The local prompt and UI tests start the agents as processes and never touch the charts.

Measured (a real install of the whole umbrella into a throwaway kind cluster, published images, Docker VM of 12 GB; the cluster was deleted afterwards):

| Question | Result |
|----------|--------|
| Memory | 31 containers, 7.3 GiB working set, kind node at 8 to 8.6 GiB while ClickHouse, Grafana and NATS were still starting. Python services take 390 to 580 MB each. |
| Disk | 21 GB of unpacked layers in the node for 18 published images, because images built on separate runners share no layers. Built together on one host with the CI Dockerfile, two images shared 8 of 11 layers (1.15 GB each, the second build took 16 s against 39 s), so 17 images need about 1.2 GB plus small layers. |
| Time | helmfile hit its 600 s timeout: the kubelet pulls one image at a time, so the small NATS, ClickHouse and Grafana images waited about 7 minutes behind the large ones. Preloading removes the wait. |
| Runner | The repository is public: a standard Linux runner has 4 vCPU, 16 GB RAM and 14 GB of disk (GitHub documentation). Larger runners need a Team or Enterprise plan. |
| Product bug found | The recruiter pod crashes: `invalid literal for int(): 'tcp://10.96.89.159:8881'`. Kubernetes injects `RECRUITER_PORT` for the service named `recruiter`, which is also the application's port variable. The fix is `enableServiceLinks: false` in the charts. Local compose never shows it. |

Gaps in the charts for tests: no value sets `LITELLM_PROXY_BASE_URL` and `LITELLM_PROXY_API_KEY` (the fake proxy cannot reach a pod); there is no Directory stack for the recruiter (its `directoryClientServerAddress` is external; the compose file holds the stack); no way to give a pod the test-only switches that the local harness sets (`VIETNAM_FARM_SESSION_PER_REQUEST`, `RECRUITER_SESSION_WHEN_MISSING`, the weather stub and fallback); the images must be built from the working tree and loaded, with `pullPolicy` and `tag` overridden.

Decisions so far (confirmed by the user):

1. The model proxy reaches the pods through one optional chart secret entry holding both values (`LITELLM_PROXY_BASE_URL` and `LITELLM_PROXY_API_KEY`), rendered only when set. The Azure path is not faked, so the pods send the requests that the recordings hold.
2. The Directory comes from the upstream AGNTCY Directory Helm chart (`oci://ghcr.io/agntcy/dir/helm-charts/dir`, v1.8.0 like the compose file) with its own Postgres and Zot, authentication and authorization off and a cluster internal service on port 8888. The recruiter chart points at that service. No chart of our own.

Proposal, to confirm:

3. Images: build the 17 images from the working tree with the CI Dockerfile on one host, push them to a registry container on the kind network, and let the charts pull from it (`repository`, `tag` and `pullPolicy: IfNotPresent` overridden). A registry pushes only the missing layers, which `kind load` per image does not.
   Revised while implementing 11.3: no registry container. On Docker Desktop the daemon runs in a VM and cannot reach a port that the host publishes, so `docker push 127.0.0.1:<port>` fails (verified here, it works on a Linux runner). The images are loaded into the nodes with `docker save --platform <platform> <image> | docker exec -i --privileged <node> ctr --namespace=k8s.io images import --digests --snapshotter=overlayfs -`, which works on both and stores shared layers once in containerd. `kind load docker-image` fails with `content digest not found` for images that the containerd image store of Docker 29 holds as multi-platform indexes. The charts take `image.pullPolicy: IfNotPresent`.
4. The fake proxy runs as a container on the kind Docker network, so a pod reaches it by container name. Verified in the first implementation task.
5. One job per group (auction, logistics, supply chain, recruiter), each with only its charts plus SLIM, NATS and external-secrets (the recruiter job also installs the Directory chart). Each job builds only its images, runs a readiness smoke test and then the prompt and UI tests of the group against the cluster. Estimated at 3 to 6 GB in the cluster.
6. The observability stack (ClickHouse, OpenTelemetry collector, Grafana) is off in those jobs and gets a job of its own: the auction group plus the stack, one prompt through the fake model, then checks that traces of the services arrive in ClickHouse (`otel_traces` has rows for the services), that the Grafana datasource reports healthy through its API and that the provisioned dashboard exists. The stack adds about 1.5 to 2 GB and a plugin download at Grafana start (`GF_INSTALL_PLUGINS`), a network dependence that this job isolates.
7. A job with every group and the stack together (the full umbrella) is possible on paper (about 8 to 10 GB of memory) but is tight on a standard runner next to Docker and a browser, so it is offered as a manual and tag triggered job that is not required, and becomes required only if it proves stable.

Implemented in 11.5 (UI tests against the cluster):

8. The prompt cases run in a cluster through the UI suite, not through the backend pytest cases: `task test:ui -- lungo --cluster <role>` starts `scripts/kind/serve.bash`, which forwards the supervisor and the Agentic Workflows API of the cluster to the host, writes the ready file of the serve run (same manifest as on the host, with the replay proxy of the cluster for the scope control) and waits for the stop. The page is served on port 3000 because the services allow only that origin for CORS. The backend prompt cases are not repeated in the cluster: they exercise the same code through the same recordings on the host, and the UI cases already send each prompt through the page to the services in the cluster. No prompt is excluded: every case of the four groups ran (logistics 6, auction 19, supply chain 9, recruiter 7 passed on this machine).
9. The cluster must behave like the host test processes for the replay to match, so the generated values set what the host serve run sets: `VIETNAM_FARM_SESSION_PER_REQUEST=true` (a farm session per request, else the history grows with every prompt on a long-lived pod), `RECRUITER_SESSION_WHEN_MISSING=new` (a page load is a new conversation), `CACHE_ENABLED=false` for the recruiter, the Open-Meteo stub for the weather service, and empty Identity settings are left unset so the code defaults apply. `helm sync` does not restart a pod whose configmap changed, so on a cluster that is already up the deployments are restarted by hand; a new cluster needs nothing.
10. A host copy of a role image is redundant once the node has it, and the disk of the Docker VM (63 GB here, 14 GB on a GitHub runner) is the limit when roles run one after another, so `load_images.bash` and `run_group.bash` take `--remove-images`, which CI passes.
11. The observability job checks the stack through the services that read it, not through the UI: after the smoke prompt, `observability_check.bash` counts the spans of the `lungo%` services in `default.otel_traces` (`kubectl exec` into the ClickHouse pod), asks the API of Grafana for the health of the provisioned datasource `clickhouse-ds` and for the dashboard `lungo-dashboard`. It retries each check for up to 3 minutes because the collector batches and Grafana installs its plugin at start. The Grafana plugin is pinned to the version that was current (4.25.0) with the non-deprecated `GF_PLUGINS_PREINSTALL_SYNC`, so a new plugin release cannot change the job and Grafana serves only after the plugin is in. Preinstalling it in an image was left out: it would still download the plugin once (at the image build) and adds an image to build, pin and load; the pin removes the drift, which is the failure that matters. The synchronous mode also installs the default apps of Grafana (Loki and Pyroscope explorers and others) before it serves, which adds a few seconds.

## Risks / Trade-offs

- [Recordings go stale when a prompt, a system prompt or a tool schema changes] → the request hash then misses and the test fails loudly with the nearest key, and a task re-records that prompt.
- [100 real calls per prompt cost money and time, and 18 plus 3 prompts multiply with agent steps] → record one prompt at a time, make the sample count configurable, and keep recordings of unchanged prompts.
- [Modal replay hides variance that real users see] → sampling mode with a seed runs in a separate test, and calibration encodes the variance into thresholds.
- [Sequence prompts (recruiter) and shared state between prompts] → case files declare the sequence and tests replay earlier steps first.
- [Similarity checks need the sentence-transformers model, which downloads at first use and may fail offline] → keep the existing skip with a clear message in real mode, and make the fake-mode CI path use the cached model or the term checks only (decided in the corto environment commit).
- [Recording files grow large] → dedupe identical responses with counts, and store only the final message of a stream.
- [Pixel baselines flake across machines] → render with a pinned browser in CI, mask model text, and set a tolerance.
- [Lungo UI needs many processes] → one Playwright global setup starts them and reuses the existing process helper.

## Migration Plan

Additive. The existing tests keep running until the refactor group moves them onto the shared helpers one directory at a time, each in its own commit. Rollback is reverting a commit, and nothing in the product depends on the test kit.

## Open Questions

None that change the specs or the tasks. Settled with the user:

- Recordings live per project, under `<project>/tests/recordings/`, so each project owns its recordings. `llm_testkit` holds code only.
- The recruiter is a component, not a full project. It is in scope only as an investigation: check whether it has prompts or LLM paths that the same quality control (marker, recorded replay through the fake proxy) can cover with little work. If nothing is worth doing, that is the result and it is recorded here. The recruiter has its own LLM configuration (`recruiter/.env.example`), which the investigation reads first.
