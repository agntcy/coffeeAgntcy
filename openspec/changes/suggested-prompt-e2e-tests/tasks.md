# Tasks

Each task is one commit unless it says otherwise. A prompt fix for flakiness or a bad answer is always a separate commit, followed by a new recording. Order follows the issue: the backend with the real model first, then the UI, then the fake proxy and the unification.

## 1. Shared test environment (one commit)

- [x] 1.1 Verify that the ADK callers (Vietnam farm, recruiter supervisor, `pattern_chat`) send their model calls to `LITELLM_PROXY_BASE_URL` when it is set. Verify by a unit test or a recorded request against a local stub.
- [x] 1.2 Create the `llm_testkit` package with its lock file, the prompt-source loader (corto file, lungo per-supervisor files and endpoints), the prompt identifier function and the coverage helper. Verify with unit tests that run `uv run pytest` in the package and that the loader returns 3 corto and 18 lungo prompts from the real files.
- [x] 1.3 Register the `llm` marker in corto and lungo `pyproject.toml` and load the plugin from their `tests/conftest.py` through the pythonpath, add the model-choice plugin (decision 6) and the session fixtures. Verify with unit tests of the choice matrix (override, CI, credentials, none) and that strict markers accept `llm`.
- [x] 1.4 Add `-m "not llm"` next to the existing `--ignore` in the corto and lungo jobs of `test.yaml` (`test-reusable.yaml` passes `test_paths` through unchanged). Verify with `actionlint` and the repository workflow checks.
- [x] 1.5 Add the README entries (`llm_testkit`, corto and lungo test READMEs), the `AGENTS.md` index entry and the rule `suggested-prompt-tests`. The Taskfile entry and skill for running real-model prompt tests come with the first prompt test (3.1), because nothing runs them before. Verify with `task check:all`.

## 2. Recording infrastructure (one commit)

- [x] 2.1 Add the proxy record mode: forward to the upstream, normalize and key requests, store weighted responses, scrub secrets. Verify with unit tests against a stub upstream, including the sum-to-one probability and the replace-on-rerecord scenarios.
- [x] 2.2 Add the recorder driver that sends one prompt N times through the real pipeline (default 100) and the calibration tool (decision 9). Verify with a dry run against the stub upstream and a test of the 95 percent gate.
- [x] 2.3 Add the Taskfile entries `llm:record` and `llm:calibrate`, their shell wrappers with bats tests, and the skill `recording-prompt-responses`. Both are generative actions, so they are not part of `task check:all`. Verify with `task check:all`.

## 3. Corto backend prompts, real model (one commit per prompt)

- [x] 3.1 Add the expectations-only case file for "What are the flavor profiles of Ethiopian coffee?" (migrated from the hardcoded `prompt_cases.json`), the shared `llm_support` helpers, and the prompt test over SLIM and NATS. Recorded 100 samples (cache bypassed, 100 distinct answers), calibrated: 100 of 100 pass (lowest observed similarity 0.77, floor 0.70 after the margin rule of task 3.3), and the test passes in real mode. The coverage test for all three prompts comes with 3.3, because it would fail until then.
- [x] 3.2 Add the case file for "What does coffee harvested in Colombia in the summer taste like?" (migrated from the hardcoded list). Recorded 100 samples (100 distinct answers), calibrated: 100 of 100 pass with required terms `colombia`, `summer`, `acid` and `min_similarity` 0.70 (lowest observed similarity 0.77), and the test passes in real mode over SLIM and NATS.
- [x] 3.3 Add the case file for "What is the flavor of coffee from Brazil?", the coverage test over all served corto prompts (case and 100-sample recording for each, no stale files), and remove the superseded sommelier test and `prompt_cases.json`. Recorded 100 samples, calibrated: 100 of 100 pass with required terms `brazil`, `nut`, `acid` and `min_similarity` 0.75 (lowest observed similarity 0.81). The first real run of all three prompts failed once: a Colombian answer scored 0.7456 against an observed minimum of 0.77, so the floor rule became the lowest observed similarity minus 0.05, rounded down to 0.05, and the floors of the Ethiopian and Colombian prompts moved to 0.70 in a separate commit.
- [x] 3.4 For each prompt below the stability bar, fix the prompt or the agent in a separate commit and record again. Verified by `task llm:calibrate`: all three corto prompts pass 100 of 100, so no prompt fix was needed. The floors of two prompts were widened in a separate commit (see 3.3).

## 4. Lungo backend prompts, real model

- [x] 4.1 Lungo environment: the harness `_prompt_support` (groups, case files with `agents` and `after`, sequences), the generic prompt test, the coverage test over all 18 prompts with `PENDING.txt`, and `llm_testkit` support for entry extras and case metadata. Verified: the coverage test failed naming exactly the 18 prompts before `PENDING.txt` existed, and a throwaway real case (Brazil inventory, 3 samples) ran through the harness and the recorder, then was removed. The recruiter and supply chain runners come with their own prompts (4.4, 4.5), because they need the directory stack and NDJSON parsing.
- [ ] 4.2 One commit per auction prompt (5 buyer, 2 purchaser, 7 in all): test, recording, calibration. Verify as in 3.1 for each. Done so far: `lungo-auction-buyer-2-335fc667` (Brazil inventory: 100 samples, 12 distinct final answers where only the amount varies, 46 distinct responses at one model step, 100 of 100 pass with terms `brazil`, `inventory`, `pounds`). The existing auction tests use prompts worded differently from the served ones, so the served prompts were never tested as served. `lungo-auction-buyer-4-eba1c221` (Vietnam inventory, google-adk path: 100 samples, 84 distinct final answers, 346 request entries and an 883 KB recording, 100 of 100 pass with terms `vietnam`, `inventory` and a required pattern for an amount with a unit, because 2 answers say `lbs` and not `pounds`). `lungo-auction-buyer-3-e9d41021` (Colombia inventory with the weather MCP and its stub: 100 samples, 32 distinct final answers, up to 24 distinct responses at one step, 100 of 100 pass with terms `colombia`, `farm` and an amount-with-unit pattern; every answer says `lbs`). `lungo-auction-purchaser-0-b066d0db` (Colombia order: 100 samples, 100 distinct answers, 206 request entries and a 729 KB recording, 100 of 100 pass with terms `successful`, `order id`, `tracking number`; the run logs connection errors of the workflow event middleware, which tries to publish events to an agentic-workflows API that is not running in these tests, and touches no model traffic). `lungo-auction-purchaser-1-decab67b` (Brazil order: refused by identity verification because the Brazil farm has no identity service, 100 samples with one identical answer and a 7 KB recording, expected HTTP statuses 200 and 500, 100 of 100 pass; the case file key `statuses` was added for it). `lungo-auction-buyer-0-c371d360` (broadcast yield to all three farms: 100 samples, 94 distinct final answers, 304 request entries, up to 28 distinct responses at one step and a 787 KB recording committed as is, 100 of 100 pass with the three farm names, `yield` and an amount-with-unit pattern).
- [ ] 4.3 One commit for the logistics prompt. Verify as in 3.1.
- [ ] 4.4 One commit per recruiter prompt (6 in all, `seq:1..5` in order and the untagged one last). Verify as in 3.1 for each.
- [ ] 4.5 One commit per supply chain prompt (4 in all). Verify as in 3.1 for each, with structure checks and without asserting PASS.
- [ ] 4.6 Separate fix commits for prompts below the stability bar, each followed by a new recording. Verify the gate for each.

## 5. UI test environment (one commit)

- [ ] 5.1 Add Playwright to lungo's frontend and a global setup that starts the backend processes and the dev server against the chosen model. Reuse corto's config for the corto page. Verify that one smoke test passes in both frontends.
- [ ] 5.2 Add the page object and fixtures for the menu, the prompt dropdown and the chat, the screenshot baseline and update task, and the masking of model text. Verify that a baseline is created and re-compared without difference.
- [ ] 5.3 Add the Taskfile entry `test:ui`, docs and skill. Verify with `task check:all`.

## 6. UI page and prompt tests, real model (one commit per page, then one per prompt)

- [ ] 6.1 Corto page tests: prompt list loads from the backend and the page shows no error. Then one commit per corto prompt (3). Verify each by running it in real mode.
- [ ] 6.2 Lungo "Publish Subscribe" page, then one commit per prompt (7). Verify each in real mode.
- [ ] 6.3 Lungo "Publish Subscribe Streaming" page, then one commit per prompt (7), checking that the response arrives in more than one update. Verify each in real mode.
- [ ] 6.4 Lungo "Group Messaging" page, then its prompt (1). Verify each in real mode.
- [ ] 6.5 Lungo "A2A HTTP (Recruiter)" page, then one commit per prompt (6). Verify each in real mode.
- [ ] 6.6 Lungo "Supply Chain Commitment" page, then one commit per prompt (4). Verify each in real mode.
- [ ] 6.7 A test that a documentation-only entry offers no prompts. Verify by running it.

## 7. Fake proxy (one commit for the environment, then one per concern)

- [x] 7.1 Add the replay mode with streaming re-chunking, modal and sampling modes, and the unknown-request error. Verify with unit tests for each replay scenario of the proxy spec. Done: `ReplaySet` and `ReplayProxy` (modal and seeded sampling, merged recordings so a chain is found request by request, streaming re-chunking, 422 with the nearest recorded request and the differences). The recording gained a `model` field, because the model name is part of every key (the 21 existing recordings were backfilled with it: the one line added to each file). 19 unit tests.
- [x] 7.2 Add the Taskfile entry `llm:proxy` and the fake-mode startup in the plugin, with the free port and environment export. Verify that a corto prompt test passes in fake mode against its recording, and fails with the nearest-key error after its recording is edited. Done: `task llm:proxy` (script, bats test, skill), the fake-mode startup in the plugin (free port, session key, recorded `LLM_MODEL`, container URL), and the fake-mode skip of the corto prompt tests removed (the lungo prompt tests stay skipped in fake mode until 7.3). Verified: the 6 corto prompt tests pass in fake mode against their recordings with no credentials (2 min), and after one recording was edited the test fails with the nearest-request message and the session ends with exit code 1.

- [ ] 7.3 Make replay sample-coherent. Found by running the lungo auction prompts in fake mode: 8 of 14 pass (the single farm prompts and the refusal), but the farm broadcasts and the Colombia order fail with "no recording for this request". Cause: the agents' own model answers vary between runs (each farm invents its yield), a later request (the aggregator) contains the earlier answers, and modal replay picks each answer independently, so it builds a combination that was never recorded (compared with fresh requests, the only difference is the farm yield numbers inside one message). Exact request keys cannot match that, and the recordings hold no link between the responses of one sample. Needs: the recording tags every response with the samples it occurred in, the replay narrows to the samples compatible with the responses already served (most probable among them, reset when none is left and at each test), and the affected prompts are recorded again. Decision to bring to the user before any work: recording cost, and what stays skipped in fake mode meanwhile.

## 8. Unify the suites

- [ ] 8.1 Make backend tests default to the fake proxy locally and switch to the real model with credentials in `.env`, and refactor the existing LLM tests onto the shared helpers one directory per commit. Verify with the choice matrix tests and by running each existing LLM test in fake and real mode.
- [ ] 8.2 Make the UI suite follow the same choice. Verify by running one page in both modes.
- [ ] 8.3 Update `test.yaml`, `test-reusable.yaml` and `fe-ci.yaml`: full backend and UI suite against the fake proxy on PRs, main and tag pushes, never the `llm` tests, no model secrets. Today `test.yaml` triggers only on pushes to main and on pull requests, so tag pushes must be added to its triggers, together with the new `llm_testkit` and recordings paths, a job that runs the `llm_testkit` unit tests, and the `-m "not llm"` exclusion for the recruiter once it registers the marker (task 9.2). Verify with `actionlint`, the permissions check and a CI run on the branch.
- [ ] 8.4 Update the test READMEs and `AGENTS.md`. Verify with `task check:all`.

## 9. Recruiter component

- [ ] 9.1 Investigate the recruiter (`recruiter/tests/integration/llm/`: `test_a2a.py`, `test_agent_evaluator_llm.py`, `test_caching.py`, and its own LLM configuration) for what the same quality control would take: an `llm` marker, a fake-proxy run in CI, recorded responses. Verify by writing the findings into `design.md` (what is worth doing, what is not and why).
- [ ] 9.2 For each worthwhile item from 9.1, one commit (marker registration, proxy wiring, recordings, CI). If 9.1 finds nothing worth doing, skip this task and note it in `design.md`. Verify each commit with the recruiter suite in fake and real mode.

## 10. Explicit expected outcomes on selectable prompts (last task)

Raised while recording the auction prompts: the Brazil order prompt, "I'd like to buy 100 lbs of coffee at USD 250 price from Brazil", reads like a regular order but its designed outcome is a refusal (the Brazil farm has no identity service). A user who selects it cannot tell that from the prompt text. The expected outcome should be explicit on the prompt the user selects, without being sent to the agent as part of the input prompt.

What exists today, found by reading the code:

- A served prompt entry is `{prompt, description}` (`PromptTypes.ts`). The dropdown shows both, and selecting one puts `prompt` into the input, which is then sent as typed. So `description` is the only place an explanation can live today, and it is shown only in the dropdown.
- The supply chain prompts do two things. Their `description` states the expected behavior ("Different meanings of delivery...", "Invented capacity: ... no plan meets the deadline"). The case is also encoded as a closing tag of the prompt text, `(ambiguous/baseline)`, which is sent to the agent and read by a fixed rule in `agents/supervisors/supply_chain/selection.py` (precedence: explicit request fields, then the tag, then an LLM reading the prompt, then the defaults). So that tag is expected-outcome information inside the input, which is what this task wants to avoid.
- No prompt carries a separate field for its expected outcome, and nothing strips such information before sending.

- [ ] 10.1 Investigate how to show the expected outcome of a selected prompt without sending it. Cover at least: a new optional field of a served entry (for example `expected_outcome`) shown as a label or chip next to the selected prompt and left out of the sent text; moving the supply chain case tag out of the prompt text into such a field (the request already accepts explicit `case` and `configuration` fields, which outrank the tag); and what the UI tests of group 6 need to assert for it. List which served prompts have a non-obvious outcome (the Brazil order, and the four supply chain prompts at least). Verify by writing the findings, the options with their trade-offs and a recommendation into `design.md`, and bring the decision to the user before any change.
- [ ] 10.2 Implement the decided option in its own commits: the served prompt files, the supervisors' `/suggested-prompts` responses, the frontend display, the OpenAPI schema if it describes the entry, and the prompt tests and UI tests that check it. Verify with the frontend checks (`npm run check`), the backend unit tests and the UI tests of group 6.

## Workflow follow-up

- Archive this change with `openspec archive` before the pull request, per the plan-with-openspec rule.
- Refine the body of #892 from the final version of these tasks.
