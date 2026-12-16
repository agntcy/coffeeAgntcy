# llm-record-replay-proxy Specification

## Purpose
Defines how model responses are recorded from the real model, stored with their probabilities, and replayed by a fake model proxy, and how a test run chooses between the fake and the real model.

## Requirements

### Requirement: Recording samples per prompt
The recorder SHALL send a suggested prompt through the real pipeline a configurable number of times (default 100) and store, for every distinct model request it sees, the distinct responses with the number of times each occurred and the resulting probability.

#### Scenario: One hundred samples
- **WHEN** the recorder runs for one prompt with the default sample count
- **THEN** the recording holds 100 samples, and for each model request the probabilities of its distinct responses sum to 1

#### Scenario: Re-recording replaces
- **WHEN** a prompt is recorded again
- **THEN** its previous recording is replaced as a whole, never merged with the new samples

### Requirement: Recordings are committed, deterministic data
Recordings SHALL be stored as reviewable text files in the repository, keyed by project and prompt identifier, and SHALL contain no credentials, tokens or machine specific values.

#### Scenario: Secret scrubbing
- **WHEN** a recording is written
- **THEN** authorization headers, API keys and base URLs of the real proxy are absent from the file

### Requirement: Replay through an OpenAI-compatible fake proxy
The fake proxy SHALL serve the chat completion endpoint of the OpenAI API, with and without streaming, so that pointing the existing proxy settings of the applications at it needs no application code change.

#### Scenario: Replay of a recorded request
- **WHEN** an application sends a model request whose normalized form was recorded
- **THEN** the proxy returns a recorded response for it, as a stream when the request asked for one

#### Scenario: Weighted choice
- **WHEN** a recorded request has several distinct responses and the proxy runs in sampling mode with a seed
- **THEN** responses are chosen in proportion to their recorded probabilities and the same seed gives the same sequence

#### Scenario: Default stability
- **WHEN** the proxy runs without a mode
- **THEN** it returns the most probable response, so that a repeated run gives the same result

### Requirement: Unrecorded requests fail loudly
The fake proxy SHALL NOT invent a response for a request that was not recorded.

#### Scenario: Unknown request
- **WHEN** a request does not match any recording
- **THEN** the proxy answers with an error that names the nearest recorded request and the fields that differ, and the test fails

### Requirement: Choice of model for a test run
A test run SHALL use the fake proxy unless real model credentials are configured, and CI SHALL always use the fake proxy.

#### Scenario: Local run without credentials
- **WHEN** the suite runs locally and `.env` holds no real model proxy settings
- **THEN** the fake proxy is started and the applications are pointed at it

#### Scenario: Local run with credentials
- **WHEN** the suite runs locally and `.env` holds model proxy settings the applications already use
- **THEN** the suite runs against the real model and never starts the fake proxy

#### Scenario: Explicit override
- **WHEN** the variable `LLM_TEST_BACKEND` is set to `fake` or `real`
- **THEN** that choice wins over the detected credentials, and `real` without credentials is an error

#### Scenario: CI
- **WHEN** the suite runs in CI
- **THEN** it uses the fake proxy even if credentials are present
