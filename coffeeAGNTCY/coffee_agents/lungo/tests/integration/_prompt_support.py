# Copyright AGNTCY Contributors (https://github.com/agntcy)
# SPDX-License-Identifier: Apache-2.0

"""Harness of the suggested prompt tests of lungo.

Every prompt is read from the file its supervisor serves (``llm_testkit``),
never copied. A prompt takes part once it has a case file
``tests/prompt_cases/<prompt id>.json`` that holds its expectations, the
agents it needs (``agents``) and the prompts to send before it (``after``, a
sequence). ``tests/prompt_cases/PENDING.txt`` lists the served prompts whose
case does not exist yet, so the suite stays green while they are added one by
one. See ``llm_testkit/README.md``.
"""

from __future__ import annotations

from dataclasses import dataclass, field
from pathlib import Path

from llm_testkit.calibrate import load_case_meta
from llm_testkit.prompts import SuggestedPrompt, discover_prompts

from tests.integration._auction_helpers import TRANSPORT_MATRIX

# lungo/tests/integration/<this file> -> coffee_agents
AGENTS_ROOT = Path(__file__).resolve().parents[3]
TESTS_DIR = Path(__file__).resolve().parents[1]
CASE_DIR = TESTS_DIR / "prompt_cases"
RECORDING_DIR = TESTS_DIR / "recordings"
PENDING_FILE = CASE_DIR / "PENDING.txt"

ALL_PROMPTS: list[SuggestedPrompt] = discover_prompts("lungo", AGENTS_ROOT)
BY_ID: dict[str, SuggestedPrompt] = {p.prompt_id: p for p in ALL_PROMPTS}


@dataclass(frozen=True)
class Answer:
    text: str
    problems: list[str] = field(default_factory=list)


@dataclass(frozen=True)
class Group:
    """How the prompts of one supervisor are sent and read."""

    name: str
    client_fixture: str  # fixture in tests/integration/conftest.py
    transports: list  # pytest.param entries
    record_transport: str  # transport used while recording, the others skip

    def run(
        self, client, prompt: SuggestedPrompt, statuses: tuple[int, ...] = (200,)
    ) -> Answer:
        response = client.post("/agent/prompt", json={"prompt": prompt.text})
        if response.status_code not in statuses:
            return Answer("", [f"HTTP {response.status_code}: {response.text[:200]}"])
        body = response.json()
        if response.status_code != 200:
            # An expected refusal: its detail is the answer the case checks.
            detail = body.get("detail") if isinstance(body, dict) else None
            return Answer(detail if isinstance(detail, str) else response.text)
        if "response" not in body:
            return Answer("", [f"no 'response' in the body: {response.text[:200]}"])
        return Answer(body["response"])


_SLIM, _NATS = TRANSPORT_MATRIX

# Groups whose supervisor answers on /agent/prompt. The supply chain (streamed
# NDJSON with a case and a configuration) and the recruiter (needs the
# directory stack) are added with their own prompts.
GROUPS: dict[str, Group] = {
    "auction": Group("auction", "auction_supervisor_client", [_SLIM, _NATS], "SLIM"),
    "logistics": Group("logistics", "logistics_supervisor_client", [_SLIM], "SLIM"),
}


def skip_reason(
    group: Group, transport: str, recording: bool, backend_mode: str
) -> str | None:
    """Why a prompt test is skipped, or None when it runs.

    Decided before any agent is started, because starting them is the slow part.
    """
    if recording and transport != group.record_transport:
        return (
            f"recorded once, over {group.record_transport}: "
            "the model requests do not depend on the transport"
        )
    if backend_mode == "fake" and not recording:
        return "replay through the fake proxy arrives with task 7 of the change"
    return None


def case_file(prompt: SuggestedPrompt) -> Path:
    return CASE_DIR / f"{prompt.prompt_id}.json"


def recording_file(prompt: SuggestedPrompt) -> Path:
    return RECORDING_DIR / f"{prompt.prompt_id}.json"


def covered_prompts() -> list[SuggestedPrompt]:
    """Prompts that have a case file and a group the harness can run."""
    return [p for p in ALL_PROMPTS if p.group in GROUPS and case_file(p).exists()]


def agents_for(prompt: SuggestedPrompt) -> list[str]:
    return load_case_meta(case_file(prompt)).agents


def statuses_for(prompt: SuggestedPrompt) -> tuple[int, ...]:
    return tuple(load_case_meta(case_file(prompt)).statuses)


def sequence_before(prompt: SuggestedPrompt) -> list[SuggestedPrompt]:
    """The prompts to send, in order, before this one."""
    earlier = []
    for prompt_id in load_case_meta(case_file(prompt)).after:
        if prompt_id not in BY_ID:
            raise ValueError(
                f"{case_file(prompt).name}: 'after' names {prompt_id}, "
                "which is not a served prompt"
            )
        earlier.append(BY_ID[prompt_id])
    return earlier


def pending_ids() -> list[str]:
    """Served prompts whose case is still to be added."""
    if not PENDING_FILE.exists():
        return []
    lines = (
        line.split("#", 1)[0].strip()
        for line in PENDING_FILE.read_text(encoding="utf-8").splitlines()
    )
    return [line for line in lines if line]
