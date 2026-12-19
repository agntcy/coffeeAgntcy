---
name: running-ui-tests
description: >-
  Runs the browser (Playwright) tests of the corto or lungo frontend with
  task test:ui. Use when adding or changing a UI test, a frontend page, a
  suggested prompt a page serves, or when a UI test fails or hangs.
---

# Running UI tests

## What this skill does

Runs `task test:ui` (wrapping
[scripts/ui/run_ui_tests.bash](../../../../scripts/ui/run_ui_tests.bash)),
which runs `npm run test:ui` in the frontend of one project. The tests are
Node Playwright tests, the backends are Python, so they meet through
"serve mode": the Playwright global setup (`tests/ui/global-setup.ts`)
starts a pytest run (`tests/integration/ui_serve`) that starts the real
agents, the directory stack and the model proxy on free ports, writes a ready
file with the URLs and the manifest of the served prompts, and waits. The
global setup then starts the Vite dev server against those URLs, and stops
everything when the tests end (or when Node dies).

## Workflow

```
- [ ] 1. Pick the model: --backend fake replays the recordings (no model, no credentials, the default in CI); --backend real calls the real model, so ask the user first and pass --env-file.
- [ ] 2. task test:ui -- corto --backend fake
- [ ] 3. task test:ui -- lungo --group <auction|logistics|recruiter|supply_chain> --backend fake
- [ ] 4. One test only: append  -- --grep <text>  (Playwright arguments go after the second --)
- [ ] 5. Afterwards check that nothing is left: pgrep -fl "vite|ui_serve" and docker ps
```

## Notes

- UI tests check function, not looks: there are no screenshot baselines. The `pageProblems` fixture fails every test when the page logged a console error, threw, or a request failed or answered 4xx or 5xx.
- Tests use the page object `tests/ui/pages/ChatPage.ts` of the frontend, never raw locators. Pages differ: on corto a dropdown entry sends the prompt at once, on lungo it only fills the input.
- The manifest is the single source of the prompts a page must show and of
  the expectations of an answer. Never copy a prompt into a UI test.
- The shared Node helpers live in
  [coffee_agents/ui_testkit/](../../../../coffeeAGNTCY/coffee_agents/ui_testkit/)
  (`node --test tests/` there), the Python side is `llm_testkit.serve` and
  `llm_testkit.manifest`.
- A lungo group starts only the agents its covered prompts need, the
  recruiter group also starts the directory stack in Docker (about 4 minutes).
- Never print or copy the env file. Each page is one group: pick the group of
  the page under test.
