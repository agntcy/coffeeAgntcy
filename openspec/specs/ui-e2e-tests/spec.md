# ui-e2e-tests Specification

## Purpose
Defines the browser tests that drive the suggested prompts through the corto and lungo frontends and check what the user sees.

## Requirements

### Requirement: One page test per chat-enabled workflow
Each chat-enabled entry of the left-hand menu SHALL have its own page tests, even though all entries share one URL.

#### Scenario: Menu entry selected
- **WHEN** a chat-enabled workflow is selected in the left-hand menu
- **THEN** its suggested prompts are listed, taken from the backend that serves them

#### Scenario: Documentation-only entry
- **WHEN** an entry has no chat
- **THEN** it is not given prompt tests, and a test asserts that it offers none

### Requirement: One test per suggested prompt on its page
For each suggested prompt there SHALL be a UI test that selects it on its page, sends it, and checks the visible outcome.

#### Scenario: Visible result
- **WHEN** a suggested prompt is sent from the UI
- **THEN** the user message and the response are visible in the chat, the response satisfies the prompt's expectations, and the page shows no error state

#### Scenario: Streaming workflow
- **WHEN** the prompt belongs to a streaming workflow
- **THEN** the test observes the response arriving in more than one update

### Requirement: Visual expectations
UI tests SHALL compare the page against stored screenshots for the stable parts of each page, and SHALL leave the model text out of the pixel comparison.

#### Scenario: Fake proxy run
- **WHEN** the tests run against the fake proxy
- **THEN** screenshots are compared and any difference beyond the configured tolerance fails the test

#### Scenario: Real model run
- **WHEN** the tests run against the real model
- **THEN** screenshot comparison of model-dependent regions is skipped, and the semantic checks still run

### Requirement: Markers and selection
UI tests that need the real model SHALL be tagged `llm` and excluded from CI. The same tests SHALL run in CI against the fake proxy.

#### Scenario: Pull request
- **WHEN** a pull request, a push to main or a tag push runs CI
- **THEN** the UI suite runs against the fake proxy
