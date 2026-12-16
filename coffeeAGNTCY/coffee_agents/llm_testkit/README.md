# llm_testkit

Shared test tooling for the suggested prompt tests of corto and lungo. Corto and lungo import it through pytest's `pythonpath` and load its plugin from `tests/conftest.py`. It is deliberately not a locked dependency: the Docker images build from the project directory alone, and a path dependency on a sibling directory breaks `uv sync --locked` there. It holds code only. Recordings live in each project under `tests/recordings/`.

Design: [`openspec/changes/archive/2026-12-16-suggested-prompt-e2e-tests/design.md`](../../../openspec/changes/archive/2026-12-16-suggested-prompt-e2e-tests/design.md).

## What is in it

| Module | Purpose |
|--------|---------|
| `llm_testkit.backend` | Chooses the fake or the real model for a test run |
| `llm_testkit.prompts` | Reads every suggested prompt from the file that serves it, gives each a stable identifier, and lists prompts that have no case yet |
| `llm_testkit.pytest_plugin` | Applies the choice once per session, reports it in the header, adds the `llm` marker to prompt tests in real mode, and drives recording with `--llm-record` |
| `llm_testkit.normalize` | Turns a model request into its identity (model, messages, tools, output format) and hashes it into the request key shared by record and replay. Volatile parts are scrubbed: stream flags, tool call ids, dashed UUIDs, bare 32 character hex ids (`uuid4().hex`) and timestamps |
| `llm_testkit.recording` | The recording file: distinct responses per request with counts and probabilities, secret scrubbing, modal and seeded sampling |
| `llm_testkit.proxy` | OpenAI-compatible proxy on `/chat/completions` and `/v1/chat/completions`: `ModelProxy` records through the real model, `ReplayProxy` answers from recordings |
| `llm_testkit.proxy_cli` | `task llm:proxy`: serves a project's recordings as a standalone fake proxy and prints the environment to use it |
| `llm_testkit.replay` | `ReplaySet`: merges recordings, answers a request with the most probable (`modal`) or a drawn (`sample`) response, and explains a request without a recording |
| `llm_testkit.recorder` | Session recorder that attributes model traffic to a prompt |
| `llm_testkit.calibrate` and `llm_testkit.calibrate_cli` | Scores recorded samples against expectations and applies the 95 percent stability gate |

<!-- alphabetize-exempt: modules follow the order a test run uses them -->

## Which model a run uses

Rules, first match wins:

1. `LLM_TEST_BACKEND=fake` or `LLM_TEST_BACKEND=real` wins. `real` without credentials stops the run.
2. In CI (`CI=true` or `CI=1`) the fake proxy is used, even if credentials are present.
3. Real model credentials that the applications already use select the real model: `LITELLM_PROXY_BASE_URL` with `LITELLM_PROXY_API_KEY`, or `LLM_MODEL` with a provider key. They are read from the environment and from the project's `.env`, and the environment wins.
4. Otherwise the fake proxy is used.

The pytest header names the choice and the reason, for example `llm backend: fake (no real model credentials are configured)`.

## Markers

- `llm`: the test needs real model credentials. Each project registers it in `pyproject.toml`, and CI runs `-m "not llm"`.
- `prompt_e2e`: a suggested prompt test that runs in both modes. In real mode the plugin adds `llm` to it.

## Recording

`task llm:record -- <project> <prompt id> [--samples N] [--env-file PATH]` runs the prompt test once, and the test sends its prompt N times (default 100) through the recording proxy, which forwards to the real model named by the env file (`LITELLM_PROXY_BASE_URL` and `LITELLM_PROXY_API_KEY`) and writes `<project>/tests/recordings/<prompt id>.json`. `task llm:calibrate -- <project> <prompt id>` then scores the samples and says whether the prompt is stable. See the skill [recording-prompt-responses](../../../.agents/skills/repo-tooling/recording-prompt-responses/SKILL.md).

The proxy asks the upstream to bypass its response cache (`cache: {"no-cache": true}` and `Cache-Control: no-cache`), so it assumes the upstream is a LiteLLM proxy. Without that, a caching proxy answers every sample with the first answer. The model settings `LLM_MODEL` and `OPENAI_TEMPERATURE` are taken from the env file when the environment does not set them.

A prompt test takes part by using two fixtures:

```python
@pytest.mark.prompt_e2e
def test_prompt(llm_recorder, llm_samples):
    llm_recorder.begin(prompt_id)   # attribute the model traffic that follows
    for _ in range(llm_samples):    # N while recording, 1 otherwise
        answer = run_the_pipeline(prompt)
        llm_recorder.add_final(answer)  # the sample's final answer, scored later
```

The loop is inside one test run so the agents start once, not once per sample. Without `--llm-record` the recorder does nothing and `llm_samples` is 1.

## Replay: the fake model

In fake mode the plugin starts a `ReplayProxy` on a free port over every recording in `--llm-recordings-dir` (default `tests/recordings`) and exports `LITELLM_PROXY_BASE_URL`, a random session key and the recorded `LLM_MODEL`. The same prompt tests then run with no model, no credentials and no network. A prompt that has several steps (the recruiter sequence) needs no special handling: all recordings are merged, and each step's request contains the earlier conversation, so the chain is found request by request.

- `LLM_REPLAY_MODE=modal` (default) answers with the most probable recorded response, so runs agree. `LLM_REPLAY_MODE=sample` draws by probability, seeded by `LLM_REPLAY_SEED`, to exercise the variance.
- A request without a recording gets HTTP 422 and is kept. The error names the nearest recorded request, says where they differ (message count, last user message, or an earlier message, the tools or the format) and hints at `LLM_MODEL` when the model name was never recorded. Because an application may swallow the error, the session also fails at the end and prints each such request under `llm replay: requests without a recording`.
- `LLM_REPLAY_SHOW_REQUEST=1` adds the normalized form of a request without a recording to that error, to compare it with the request of the machine that made the recording (the recordings keep only a key and a summary of each request).
- Answers belong together. A recording tags every response with the samples it was given in, and a `ReplaySession` narrows to the samples still possible given the answers already served (most probable first, starting over when none is left and before every test). So several agents that each invent a value, then an aggregator that reads them all, replay as one recorded sample, never a combination that did not occur. A recording made before the tagging has no such link and falls back to the most probable answer of each request.
- Agent answers that arrive in a varying order (a broadcast whose answers an aggregator reads in arrival order) have no exact recording in a replay that is faster than the real model. Each recorded request also stores its shape (`shape_key`: the model, system and user messages, tools and output format, and only the roles of the other messages). A request without an exact recording is answered from the requests of the same shape, inside the coherent sample. A changed system prompt, user message, tool, output format or message count still has no recording. Recordings made before the shape existed match exactly only: record them again to gain it.
- Sample numbers only mean something inside one recording. Prompts share the requests of agents that ignore the difference between them (suppliers, logistics), so the recordings are merged by request but the samples keep the recording they belong to. A test calls `llm_recorder.begin(prompt id)` (also in a replay), which sets the recording in scope: the answers come from that recording whenever it has them, and from the others only when it has not. Steps of a sequence begin their own recording, and the sample numbers still link them. A run that names no recording (the UI tests) still keeps the samples of each recording apart.
- A recording stores the model name of its requests (`model`), because the name is part of every request key. A project with no recordings starts no replay.
- A streaming client gets the recorded message re-chunked (at least three updates), not the original chunks.

## Retrying a failing sample

The real model fails a prompt now and then on its own (1 to 3 samples in 100). A test that uses `llm_retries` tries a failing sample again, `LLM_SAMPLE_RETRIES` times (default 1, so 2 attempts overall; never in a replay, which answers the same every time). The traffic of a failed attempt is not recorded. A retry is never silent: each failed attempt that is tried again is logged as a warning (shown on a failure, or always with `-o log_cli=true`), the run fails when more than `LLM_MAX_RETRY_RATE` of its samples (default 0.10, and always more than one) needed one, and a sample that fails every attempt fails the run. `llm_testkit.retry` holds the loop (`run_sample_with_retries`) and the budget (`retry_budget_problem`).

`task llm:proxy -- <project>` serves the same replay by hand, for a manual run of an application or of the UI.

## Reaching the proxy from a container

The recording and replay proxies bind to 127.0.0.1 unless `LLM_PROXY_BIND_HOST` says otherwise. Set `LLM_PROXY_BIND_HOST=0.0.0.0` when a container has to reach it (the lungo recruiter service runs in Docker; the lungo `tests/conftest.py` sets it for you): the plugin then also exports `LLM_PROXY_CONTAINER_URL`, the address a container uses for the host (`http://host.docker.internal:<port>`). The session key in `LITELLM_PROXY_API_KEY` is random for every run and the proxy rejects any other key, because the proxy forwards with the real upstream key and must not answer a stranger on the network.

## Case files

A case file holds the expectations of one prompt (`required_terms`, `required_patterns`, `forbidden_terms`, `similarity_references`, `min_similarity`). A required pattern is a case-insensitive regular expression that must match somewhere in the answer, for what terms cannot say, such as an amount with a unit when the unit varies (`pounds` or `lbs`); an invalid pattern is an error when the case is loaded. and, for projects whose prompts need more than one agent, case metadata: `agents` (what to start), `after` (ids of the prompts to send first, a sequence) and `statuses` (HTTP statuses that are expected outcomes, default `[200]`, for a prompt whose designed outcome is a refusal). `load_expectations` and `load_case_meta` read them, and both reject unknown keys, so a typo is an error. A prompt entry's other fields (the supply chain `case` and `configuration`) are kept in `SuggestedPrompt.extra`, and an `expected_outcome` (`{"kind", "text"}`, shown to the user next to the prompt, never sent to the agent) is validated when the file is loaded: both keys are required, `kind` is one of `answer_only`, `designed_failure` and `refusal`, and `text` is not empty. A case may also own a prompt that no supervisor serves (`prompt` and `group`, its id is the file name, see `case_prompt`), name the `endpoint` to send to, put `markers` on its test (the stubs the agents start with), give `options` to the runner of its group, and list `variants`: other ways to send the same prompt (a stream). A variant replays the recording of the case, because the model is asked the same, unless it says `recorded: true` and has a recording of its own (`<case id>-<variant>`).

## Enabling it in a project

Put the package on the pythonpath and register the `llm` marker in the project's `pyproject.toml`:

```toml
[tool.pytest.ini_options]
pythonpath = [".", "../llm_testkit/src"]
markers = [
    "llm: needs real model credentials",
]
```

Then load the plugin in `tests/conftest.py`:

```python
pytest_plugins = ["llm_testkit.pytest_plugin"]
```

The project already depends on `pytest` and `python-dotenv`, which the plugin needs.

## Running its own tests

```bash
cd coffeeAGNTCY/coffee_agents/llm_testkit
uv sync
uv run pytest
```
