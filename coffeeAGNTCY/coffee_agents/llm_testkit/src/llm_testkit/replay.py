"""Replay: answer a model request from recordings.

A ``ReplaySet`` merges the recordings it is given (a whole recordings
directory, so the chain of a sequence is found without knowing which prompt
asks) and answers a request with the response recorded for the same
normalized request: the most probable one (``modal``), or one drawn by
probability from a seeded generator (``sample``).

Answers are chosen to belong together. A later request of an agent run
contains the earlier answers of the same run (a broadcast to three farms that
each invent a yield, then an aggregator that reads all three), and a recording
of 100 samples holds only the combinations that occurred. A ``ReplaySession``
therefore remembers which recorded samples are still possible, and picks each
answer, most probable first, among those given in them. It starts over when
nothing is left, and on ``reset()`` (the plugin calls it before every test).
Recordings made before the samples were tagged have no such link and fall back
to the most probable answer of each request on its own. A request whose
earlier agent answers arrived in another order than recorded is answered from
the recorded requests of the same shape (``shape_key``). A request that was never
recorded is an error that names the nearest recorded request, because
normally it is a recorded request that changed a little (a system prompt, a
tool schema, the model name).
"""

from __future__ import annotations

import difflib
import json
import os
import random
from collections.abc import Iterable
from pathlib import Path

from llm_testkit.normalize import normalize_request, request_key, shape_key
from llm_testkit.recording import Recording, response_signature, summarize

MODES = ("modal", "sample")

# Set it to print the normalized form of a request without a recording, to compare
# with the request of another machine that has one (a recording made elsewhere).
SHOW_REQUEST_VARIABLE = "LLM_REPLAY_SHOW_REQUEST"


class ReplaySession:
    """The recorded samples that the answers served so far could belong to."""

    def __init__(self) -> None:
        self.remaining: frozenset | None = None  # None: every sample
        # The recording the test is replaying (its prompt id). Sample numbers
        # only mean something inside one recording, so while a scope is set
        # the answers come from that recording whenever it has them.
        self.scope: str | None = None

    def reset(self) -> None:
        self.remaining = None

    def owns(self, samples) -> bool:
        """Was the response given in a sample of the recording in scope?"""
        return samples is not None and any(r == self.scope for r, _ in samples)

    def view(self, samples):
        """The sample numbers of a response that count: those of the recording
        in scope when it has any, else all of them (a recording of another prompt
        that shares the request). With no scope they stay (recording, number)
        pairs, so the samples of two recordings are never taken for each other."""
        if samples is None:
            return None
        if not self.scope:
            return samples  # (recording, number) pairs: no recording is preferred
        mine = frozenset(n for r, n in samples if r == self.scope)
        return mine or frozenset(n for _, n in samples)


class UnknownRequest(Exception):
    """The request has no recording. The message says what is nearest."""


class ReplaySet:
    def __init__(self, recordings: Iterable[Recording] = ()) -> None:
        # key -> (summary, {response signature -> [body, count, samples or None]})
        self._entries: dict[str, tuple[str, dict[str, list]]] = {}
        self._by_shape: dict[str, list[str]] = {}  # shape key -> request keys
        self.models: set[str] = set()
        for recording in recordings:
            self.add(recording)

    @classmethod
    def from_directory(cls, directory: Path) -> "ReplaySet":
        files = sorted(Path(directory).glob("*.json"))
        return cls(Recording.load(path) for path in files)

    def add(self, recording: Recording) -> None:
        if recording.model:
            self.models.add(recording.model)
        for key, shape in recording.shapes().items():
            keys = self._by_shape.setdefault(shape, [])
            if key not in keys:
                keys.append(key)
        for key, summary, responses in recording.items():
            _, merged = self._entries.setdefault(key, (summary, {}))
            for body, count, numbers in responses:
                # Sample numbers only mean something inside their own recording:
                # two prompts share the requests of agents that ignore the
                # difference, so number 43 of one must not pass for number 43
                # of the other.
                samples = (
                    None
                    if numbers is None
                    else frozenset((recording.prompt_id, n) for n in numbers)
                )
                # Same key in two recordings: the same response adds up.
                signature = response_signature(body)
                known = signature in merged
                slot = merged.setdefault(signature, [body, 0, samples])
                slot[1] += count
                if known:
                    # Sample numbers of two recordings only belong together when
                    # both are tagged; an untagged one makes the response untagged.
                    slot[2] = None if (slot[2] is None or samples is None) else slot[2] | samples

    def __len__(self) -> int:
        return len(self._entries)

    def respond(
        self,
        request: dict,
        mode: str = "modal",
        rng: random.Random | None = None,
        session: ReplaySession | None = None,
    ) -> dict:
        """The recorded response, or UnknownRequest."""
        key = request_key(request)
        found = self._entries.get(key)
        if found is not None:
            responses = list(found[1].values())  # [body, count, samples]
        else:
            responses = self._same_shape(request)
            if not responses:
                raise UnknownRequest(self._explain(request, key))
        session = session or ReplaySession()

        # Weight of each response: how many of the still possible samples it
        # was given in. Untagged recordings keep their own count.
        def weight(response: list) -> int:
            samples = session.view(response[2])
            if samples is None or session.remaining is None:
                return len(samples) if samples is not None else response[1]
            return len(samples & session.remaining)

        if session.scope and any(session.owns(r[2]) for r in responses):
            responses = [r for r in responses if session.owns(r[2])]
        weights = [weight(r) for r in responses]
        if not any(weights):
            session.reset()  # nothing fits what was served: start over
            weights = [weight(r) for r in responses]
        if mode == "sample":
            rng = rng or random.Random()
            best = rng.choices(range(len(responses)), weights=weights)[0]
        else:
            best = 0
            for index in range(1, len(responses)):
                if weights[index] > weights[best]:
                    best = index
        samples = session.view(responses[best][2])
        if samples is not None:
            session.remaining = (
                samples if session.remaining is None else samples & session.remaining
            )
        return responses[best][0]

    def _same_shape(self, request: dict) -> list[list]:
        """The responses given to the requests that differ from this one only
        in what the agents produced (see ``shape_key``), merged."""
        merged: dict[str, list] = {}
        for other in self._by_shape.get(shape_key(request), []):
            for signature, (body, count, samples) in self._entries[other][1].items():
                slot = merged.setdefault(signature, [body, 0, samples])
                if slot[2] is not samples:
                    slot[2] = (
                        None if (slot[2] is None or samples is None) else slot[2] | samples
                    )
                slot[1] += count
        return list(merged.values())

    def _explain(self, request: dict, key: str) -> str:
        summary = summarize(normalize_request(request))
        lines = [f"no recording for this request (key {key[:12]}): {summary}"]
        model = request.get("model")
        if self.models and model not in self.models:
            lines.append(
                f"the model {model!r} was never recorded, the recordings use "
                f"{sorted(self.models)}: set LLM_MODEL to one of them"
            )
        summaries = {value[0]: other for other, value in self._entries.items()}
        close = difflib.get_close_matches(summary, list(summaries), n=1, cutoff=0.0)
        if close:
            lines.append(
                f"nearest recorded request (key {summaries[close[0]][:12]}): {close[0]}"
            )
            lines.append(_differences(summary, close[0]))
        lines.append(
            "the request changed since it was recorded: record the prompt again "
            "(task llm:record)"
        )
        if os.environ.get(SHOW_REQUEST_VARIABLE):
            lines.append("the request as the replay normalized it:")
            lines.append(
                json.dumps(normalize_request(request), indent=1, sort_keys=True)
            )
        return "\n".join(lines)


def _differences(wanted: str, recorded: str) -> str:
    """Where two request summaries differ: message count and last user text."""
    count_w, _, last_w = wanted.partition(", last user: ")
    count_r, _, last_r = recorded.partition(", last user: ")
    parts = []
    if count_w != count_r:
        parts.append(f"messages: asked {count_w}, recorded {count_r}")
    if last_w != last_r:
        parts.append("last user message differs")
    if not parts:
        parts.append(
            "same message count and last user message: the difference is in an "
            "earlier message, the tools or the output format"
        )
    return "differences: " + "; ".join(parts)
