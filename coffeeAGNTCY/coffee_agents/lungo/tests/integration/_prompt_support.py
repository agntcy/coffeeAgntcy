# Copyright AGNTCY Contributors (https://github.com/agntcy)
# SPDX-License-Identifier: Apache-2.0

"""Harness of the suggested prompt tests of lungo.

Every prompt is read from the file its supervisor serves (``llm_testkit``),
never copied. A prompt takes part once it has a case file
``tests/prompt_cases/<prompt id>.json`` that holds its expectations, the
agents it needs (``agents``) and the prompts to send before it (``after``, a
sequence). ``tests/prompt_cases/PENDING.txt`` lists the served prompts whose
case does not exist yet, so the suite stays green while they are added one by
one. A case may also own its prompt (``prompt`` and ``group``): a prompt that no
supervisor serves as a suggestion, such as an order that is refused or a stream,
with the id of its file. See ``llm_testkit/README.md``.
"""

from __future__ import annotations

import json
import uuid
from dataclasses import dataclass, field
from typing import Literal
from pathlib import Path
from urllib.parse import quote

from llm_testkit.calibrate import CaseMeta, load_case_meta
from llm_testkit.prompts import SuggestedPrompt, case_prompt, discover_prompts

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


def own_prompts() -> list[SuggestedPrompt]:
    """The prompts that case files own, in file name order."""
    owned = []
    for path in sorted(CASE_DIR.glob("*.json")):
        meta = load_case_meta(path)
        if meta.prompt:
            owned.append(case_prompt("lungo", meta.group, path.stem, meta.prompt))
    return owned


def case_prompts() -> list[SuggestedPrompt]:
    """Every prompt a case can belong to: the served ones and the owned ones."""
    return [*ALL_PROMPTS, *own_prompts()]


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
    protocol: Literal["prompt", "supply_chain", "pattern_chat"] = "prompt"
    # Serving the group to a browser (UI tests): the supervisor as an HTTP server
    # (uvicorn "module:app" from the lungo directory), and the VITE_* variable
    # with which the frontend finds it.
    server_app: str = ""
    frontend_env: str = ""
    # The path that answers 200 once the supervisor has built its graph.
    ready_path: str = ""

    def run(
        self,
        client,
        prompt: SuggestedPrompt,
        statuses: tuple[int, ...] = (200,),
        session_id: str | None = None,
        meta: CaseMeta | None = None,
    ) -> Answer:
        meta = meta or CaseMeta()
        if self.protocol == "supply_chain":
            return run_supply_chain(client, prompt)
        if self.protocol == "pattern_chat":
            return run_pattern_chat(client, prompt, meta.options, session_id)
        if meta.endpoint:
            return run_stream(client, prompt, meta.endpoint, meta.options)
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


def _chunks(lines) -> list[dict]:
    return [json.loads(line) for line in lines if line]


def run_stream(client, prompt: SuggestedPrompt, endpoint: str, options: dict) -> Answer:
    """A streamed answer: one JSON object per line, each with a ``response``.

    The answer is every chunk joined, or only the last one (``"answer":
    "last"``) when the case checks how the stream ends. ``min_chunks`` is how
    many chunks the stream has to give.
    """
    with client.stream("POST", endpoint, json={"prompt": prompt.text}) as response:
        if response.status_code != 200:
            response.read()
            return Answer("", [f"HTTP {response.status_code}: {response.text[:200]}"])
        lines = _chunks(response.iter_lines())
    missing = [line for line in lines if "response" not in line]
    if missing:
        return Answer("", [f"a chunk without 'response': {missing[0]}"])
    chunks = [str(line["response"]) for line in lines]
    problems = []
    wanted = int(options.get("min_chunks", 1))
    if len(chunks) < wanted:
        problems.append(f"{len(chunks)} chunks, expected at least {wanted}")
    text = chunks[-1] if options.get("answer") == "last" and chunks else "\n".join(chunks)
    return Answer(text, problems)


def run_pattern_chat(
    client, prompt: SuggestedPrompt, options: dict, session_id: str | None
) -> Answer:
    """One chat message to a workflow pattern, streamed as NDJSON ending in done."""
    path = f"/patterns/{quote(options['pattern'], safe='')}/chat"
    body = {
        "session_id": f"session://{uuid.uuid5(uuid.NAMESPACE_URL, session_id or prompt.prompt_id)}",
        "message": prompt.text,
    }
    with client.stream("POST", path, json=body) as response:
        if response.status_code != 200:
            response.read()
            return Answer("", [f"HTTP {response.status_code}: {response.text[:200]}"])
        content_type = response.headers.get("content-type", "")
        lines = _chunks(response.iter_lines())
    problems = []
    if not content_type.startswith("application/x-ndjson"):
        problems.append(f"content type {content_type!r}, expected application/x-ndjson")
    errors = [line for line in lines if "error" in line]
    if errors:
        problems.append(f"error line(s): {errors}")
    if not lines or lines[-1] != {"done": True}:
        problems.append(f"the stream does not end with done: {lines[-1:]}")
    text = "".join(str(line["response"]) for line in lines if "response" in line).strip()
    return Answer(text, problems)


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


_RUN_FILES = {"messages.jsonl", "record.json", "verdict.json"}


def _run_dirs(runs_dir: Path | None) -> set[str]:
    if runs_dir is None or not Path(runs_dir).exists():
        return set()
    return {p.name for p in Path(runs_dir).iterdir()}


def _run_dir_problems(runs_dir: Path, before: set[str]) -> list[str]:
    """A run leaves one new directory, with its messages, record and verdict."""
    new = sorted(_run_dirs(runs_dir) - before)
    if len(new) != 1:
        return [f"{len(new)} new run directories, expected one per run"]
    files = {p.name for p in (Path(runs_dir) / new[0]).iterdir()}
    missing = sorted(_RUN_FILES - files)
    return [f"the run directory lacks {', '.join(missing)}"] if missing else []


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
    runs_dir = getattr(client, "runs_dir", None)
    runs_before = _run_dirs(runs_dir)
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

    if runs_dir is not None:
        problems += _run_dir_problems(runs_dir, runs_before)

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
    "auction": Group(
        "auction",
        "auction_supervisor_client",
        [_SLIM, _NATS],
        "SLIM",
        server_app="agents.supervisors.auction.main:app",
        ready_path="/ready",
        frontend_env="VITE_EXCHANGE_APP_API_URL",
    ),
    "logistics": Group(
        "logistics",
        "logistics_supervisor_client",
        [_SLIM],
        "SLIM",
        server_app="agents.supervisors.logistics.main:app",
        ready_path="/v1/health",
        frontend_env="VITE_LOGISTICS_APP_API_URL",
    ),
    # The recruiter talks A2A over HTTP; SLIM is only the transport of the farm
    # it recruits. It needs the directory stack and the recruiter service.
    "recruiter": Group(
        "recruiter",
        "recruiter_supervisor_client",
        [_SLIM],
        "SLIM",
        services=("recruiter_stack",),
        uses_sessions=True,
        server_app="agents.supervisors.recruiter.main:app",
        ready_path="/v1/ready",
        frontend_env="VITE_DISCOVERY_APP_API_URL",
    ),
    "supply_chain": Group(
        "supply_chain",
        "supply_chain_buyer_client",
        [_SLIM],
        "SLIM",
        protocol="supply_chain",
        server_app="agents.supervisors.supply_chain.main:app",
        ready_path="/v1/health",
        frontend_env="VITE_SUPPLY_CHAIN_APP_API_URL",
    ),
    # The chat of a workflow pattern, served by the agentic workflows API. It
    # needs no agent: the model is the only thing it asks.
    "patterns": Group(
        "patterns",
        "pattern_chat_client",
        [_SLIM],
        "SLIM",
        protocol="pattern_chat",
    ),
}


def skip_reason(
    group: Group,
    transport: str,
    recording: bool,
    successor_ids: list[str] | tuple[str, ...] = (),
    variant: str | None = None,
) -> str | None:
    """Why a prompt test is skipped, or None when it runs.

    Decided before any agent is started, because starting them is the slow part.
    """
    if recording and transport != group.record_transport:
        return (
            f"recorded once, over {group.record_transport}: "
            "the model requests do not depend on the transport"
        )
    if recording and variant:
        return (
            f"the {variant} variant asks the model the same as the case: "
            "it replays that recording and is never recorded itself"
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
    return None


def agents_to_serve(group: str) -> list[str]:
    """The agents to start to serve a group: those of all its covered prompts."""
    GROUPS[group]  # an unknown group is a KeyError, not an empty list
    names: list[str] = []
    for prompt in covered_prompts():
        if prompt.group == group:
            names += [a for a in agents_for(prompt) if a not in names]
    return names


def session_id_for(prompt: SuggestedPrompt, sample: int) -> str:
    """One session per sample, so samples never share a conversation."""
    return f"{prompt.prompt_id}-sample{sample}"


def case_file(prompt: SuggestedPrompt) -> Path:
    return CASE_DIR / f"{prompt.prompt_id}.json"


def recording_file(prompt: SuggestedPrompt, variant: str | None = None) -> Path:
    """The recording of a prompt, or of its variant that has a recording of its own."""
    return RECORDING_DIR / f"{recording_id(prompt, variant)}.json"


def recording_id(prompt: SuggestedPrompt, variant: str | None = None) -> str:
    return f"{prompt.prompt_id}-{variant}" if variant else prompt.prompt_id


def unrecorded_variant(prompt: SuggestedPrompt, variant: str | None) -> str | None:
    """The variant, when it replays the recording of the case; None when the
    variant is recorded itself or is not a variant."""
    meta = meta_for(prompt)
    return None if not variant or meta.variant_is_recorded(variant) else variant


def covered_prompts() -> list[SuggestedPrompt]:
    """Prompts that have a case file and a group the harness can run."""
    return [p for p in case_prompts() if p.group in GROUPS and case_file(p).exists()]


def agents_for(prompt: SuggestedPrompt) -> list[str]:
    return load_case_meta(case_file(prompt)).agents


def statuses_for(prompt: SuggestedPrompt) -> tuple[int, ...]:
    return tuple(load_case_meta(case_file(prompt)).statuses)


def meta_for(prompt: SuggestedPrompt) -> CaseMeta:
    path = case_file(prompt)
    return load_case_meta(path) if path.exists() else CaseMeta()


def successors_of(prompt: SuggestedPrompt) -> list[SuggestedPrompt]:
    """The covered prompts whose sequence runs this prompt first, in served order."""
    return [
        other
        for other in case_prompts()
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
    variant: str | None = None,
) -> SampleResult:
    """One sample: the earlier prompts of the sequence, then the prompt.

    While recording, each step is attributed to its own prompt and its final
    answer is stored with it, so one run records a whole chain. The final
    answer of ``prompt`` itself is added by the caller after it checks it.
    """
    for before in earlier:
        recorder.begin(before.prompt_id)
        step = GROUPS[before.group].run(
            client,
            before,
            statuses_for(before),
            session_id=session_id,
            meta=meta_for(before),
        )
        if step.problems:
            return SampleResult(
                None,
                [f"step {before.text!r}: {problem}" for problem in step.problems],
            )
        recorder.add_final(step.text)
    meta = meta_for(prompt)
    recorder.begin(
        recording_id(prompt, variant if meta.variant_is_recorded(variant) else None)
    )
    return SampleResult(
        group.run(
            client,
            prompt,
            statuses,
            session_id=session_id,
            meta=meta_for(prompt).variant(variant),
        )
    )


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
