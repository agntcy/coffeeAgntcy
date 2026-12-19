# suggested-prompt-e2e-tests Specification

## Purpose
Defines the backend end-to-end tests of the suggested prompts of corto and lungo: where prompts come from, how tests are marked and selected, and when a prompt counts as stable.

## Requirements

### Requirement: Prompts are read from their source
Tests SHALL obtain every suggested prompt from the file or endpoint that serves it in the product and SHALL NOT keep a copy of the prompt text.

#### Scenario: Prompt added to the product
- **WHEN** a prompt is added to a served prompt list
- **THEN** the test environment picks it up, and a test for it is required before the suite passes

#### Scenario: Prompt without a case
- **WHEN** a served prompt has no case with expectations
- **THEN** a coverage test fails and names the prompt

### Requirement: One test per prompt through the whole backend
For each suggested prompt there SHALL be a test that sends it through the real backend pipeline of its project, over every message transport the project supports, and checks the response against that prompt's expectations.

#### Scenario: Corto prompt
- **WHEN** a corto suggested prompt is sent to the exchange
- **THEN** the response satisfies the expectations of that prompt over SLIM and over NATS

#### Scenario: Lungo prompt in a sequence
- **WHEN** a recruiter prompt is part of a numbered sequence
- **THEN** the test runs the earlier prompts of the sequence first

### Requirement: Expectations come from the recorded samples
Expectations of a prompt (required terms, forbidden terms, similarity threshold) SHALL be calibrated from its recorded samples and stored next to the prompt case.

#### Scenario: Threshold calibration
- **WHEN** expectations are written for a prompt
- **THEN** a similarity threshold is derived from the lowest passing percentile of the 100 samples, not guessed

### Requirement: Stability gate
A prompt SHALL count as stable only when at least 95 percent of its recorded samples satisfy its expectations. A prompt below that bar SHALL be fixed in a separate change, together with a new recording.

#### Scenario: Flaky prompt
- **WHEN** fewer than 95 of 100 samples satisfy the expectations
- **THEN** the prompt is reported as flaky and its fix is a separate commit

### Requirement: Real-model tests are marked and kept out of CI
Tests that call the real model SHALL carry the `llm` marker, which each project registers, and CI SHALL NOT run them.

#### Scenario: CI run
- **WHEN** CI runs the test suite
- **THEN** no test marked `llm` is collected, and the same prompts are exercised through the fake proxy instead

#### Scenario: Strict markers
- **WHEN** a test uses the `llm` marker in a project that did not register it
- **THEN** pytest fails under strict markers
