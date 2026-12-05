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
from typing import Literal
from pathlib import Path

from llm_testkit.calibrate import load_case_meta
from llm_testkit.prompts import SuggestedPrompt, discover_prompts

from tests.integration._auction_helpers import TRANSPORT_MATRIX
from tests.integration.helpers.supply_chain_events import read_ndjson, reply_problems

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
    # Fixtures that start what the group needs beyond the agents (a session
    # scoped fixture in tests/integration/conftest.py), requested before them.
    services: tuple[str, ...] = ()
    # The supervisor keeps the state of a conversation in a session.
    uses_sessions: bool = False
    # How a prompt is sent and read: "prompt" is POST /agent/prompt with a
    # response field, "supply_chain" is a streamed run with a record and a verdict.
    protocol: Literal["prompt", "supply_chain"] = "prompt"

    def run(
        self,
        client,
        prompt: SuggestedPrompt,
        statuses: tuple[int, ...] = (200,),
        session_id: str | None = None,
    ) -> Answer:
        if self.protocol == "supply_chain":
            return run_supply_chain(client, prompt)
        payload = {"prompt": prompt.text}
        if session_id is not None:
            # The state of a sequence (recruited agents, the selected agent)
            # lives in the session, so its prompts share one session id.
            payload["session_id"] = session_id
        response = client.post("/agent/prompt", json=payload)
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


_VERDICTS = ("PASS", "FAIL", "INVALID")


def _summary(verdict: dict) -> str:
    """The verdict as one stable line: what the case checks and the sample stores."""
    codes = ",".join(sorted(str(code) for code in verdict.get("codes", []))) or "none"
    kind = (verdict.get("case_kind") or {}).get("produced", False)
    return (
        f"verdict: {verdict.get('verdict')} | codes: {codes} | "
        f"silent: {'yes' if verdict.get('silent') else 'no'} | "
        f"kind produced: {'yes' if kind else 'no'}"
    )


def run_supply_chain(client, prompt: SuggestedPrompt) -> Answer:
    """One streamed run of the Supply Chain Commitment Buyer.

    Never asserts PASS: a baseline run may fail, even silently, and that is the
    finding the use case exists to show. A run is good when it is complete and
    well formed: the selected case is the one asked for, it produced one record
    and one verdict, every addressee of every step replied once, and it ended
    with RUN_END. The answer is the one line summary of the verdict.
    """
    case = prompt.extra.get("case")
    configuration = prompt.extra.get("configuration")
    response = client.post(
        "/agent/prompt/stream",
        json={"prompt": prompt.text, "case": case, "configuration": configuration},
    )
    if response.status_code != 200:
        return Answer("", [f"HTTP {response.status_code}: {response.text[:200]}"])

    events = read_ndjson(response.text)
    problems: list[str] = []
    statuses = [e for e in events if e["type"] == "status"]
    errors = [s for s in statuses if s.get("state") == "error"]
    if errors:
        problems.append(f"status error: {errors[0]}")
    selected = statuses[0] if statuses else {}
    if (selected.get("case"), selected.get("configuration")) != (case, configuration):
        problems.append(
            f"selected {selected.get('case')}/{selected.get('configuration')}, "
            f"asked for {case}/{configuration}"
        )
    records = [e for e in events if e["type"] == "record"]
    verdicts = [e for e in events if e["type"] == "verdict"]
    if len(records) != 1:
        problems.append(f"{len(records)} record events, expected exactly one")
    if len(verdicts) != 1:
        problems.append(f"{len(verdicts)} verdict events, expected exactly one")
    messages = [e for e in events if e["type"] == "message"]
    if not messages:
        problems.append("the group exchanged no message")
    else:
        if messages[-1].get("kind") != "control":
            problems.append("the run does not end with RUN_END")
        problems += reply_problems(messages)

    text = ""
    if len(verdicts) == 1:
        verdict = verdicts[0]["verdict"]
        if verdict.get("verdict") not in _VERDICTS:
            problems.append(f"unknown verdict {verdict.get('verdict')!r}")
        text = _summary(verdict)
    return Answer(text, problems)


_SLIM, _NATS = TRANSPORT_MATRIX

# Groups by supervisor: most answer on /agent/prompt, the supply chain streams a
# run (see run_supply_chain).
GROUPS: dict[str, Group] = {
    "auction": Group("auction", "auction_supervisor_client", [_SLIM, _NATS], "SLIM"),
    "logistics": Group("logistics", "logistics_supervisor_client", [_SLIM], "SLIM"),
    # The recruiter talks A2A over HTTP; SLIM is only the transport of the farm
    # it recruits. It needs the directory stack and the recruiter service.
    "recruiter": Group(
        "recruiter",
        "recruiter_supervisor_client",
        [_SLIM],
        "SLIM",
        services=("recruiter_stack",),
        uses_sessions=True,
    ),
    "supply_chain": Group(
        "supply_chain",
        "supply_chain_buyer_client",
        [_SLIM],
        "SLIM",
        protocol="supply_chain",
    ),
}


def skip_reason(
    group: Group,
    transport: str,
    recording: bool,
    backend_mode: str,
    successor_ids: list[str] | tuple[str, ...] = (),
) -> str | None:
    """Why a prompt test is skipped, or None when it runs.

    Decided before any agent is started, because starting them is the slow part.
    """
    if recording and transport != group.record_transport:
        return (
            f"recorded once, over {group.record_transport}: "
            "the model requests do not depend on the transport"
        )
    if recording and successor_ids:
        # A sequence is recorded in one run, through its last prompt, which also
        # records every earlier step. Recording a middle step alone would
        # replace its recording and make the recordings of the steps after it
        # stale, because their requests contain its answers.
        return (
            "record the chain through its last prompt, "
            f"{successor_ids[-1]}, which records every step of it"
        )
    if backend_mode == "fake" and not recording:
        return "replay through the fake proxy arrives with task 7 of the change"
    return None


def session_id_for(prompt: SuggestedPrompt, sample: int) -> str:
    """One session per sample, so samples never share a conversation."""
    return f"{prompt.prompt_id}-sample{sample}"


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


def successors_of(prompt: SuggestedPrompt) -> list[SuggestedPrompt]:
    """The covered prompts whose sequence runs this prompt first, in served order."""
    return [
        other
        for other in ALL_PROMPTS
        if case_file(other).exists()
        and prompt.prompt_id in load_case_meta(case_file(other)).after
    ]


@dataclass(frozen=True)
class SampleResult:
    answer: Answer | None  # None when an earlier step of the sequence failed
    problems: list[str] = field(default_factory=list)


def run_sample(
    group: Group,
    client,
    prompt: SuggestedPrompt,
    statuses: tuple[int, ...],
    earlier: list[SuggestedPrompt],
    recorder,
    session_id: str | None,
) -> SampleResult:
    """One sample: the earlier prompts of the sequence, then the prompt.

    While recording, each step is attributed to its own prompt and its final
    answer is stored with it, so one run records a whole chain. The final
    answer of ``prompt`` itself is added by the caller after it checks it.
    """
    for before in earlier:
        recorder.begin(before.prompt_id)
        step = GROUPS[before.group].run(
            client, before, statuses_for(before), session_id=session_id
        )
        if step.problems:
            return SampleResult(
                None,
                [f"step {before.text!r}: {problem}" for problem in step.problems],
            )
        recorder.add_final(step.text)
    recorder.begin(prompt.prompt_id)
    return SampleResult(group.run(client, prompt, statuses, session_id=session_id))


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
