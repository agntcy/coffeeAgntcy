"""Replay: answer a model request from recordings.

A ``ReplaySet`` merges the recordings it is given (a whole recordings
directory, so the chain of a sequence is found without knowing which prompt
asks) and answers a request with the response recorded for the same
normalized request: the most probable one (``modal``), or one drawn by
probability from a seeded generator (``sample``). A request that was never
recorded is an error that names the nearest recorded request, because
normally it is a recorded request that changed a little (a system prompt, a
tool schema, the model name).
"""

from __future__ import annotations

import difflib
import random
from collections.abc import Iterable
from pathlib import Path

from llm_testkit.normalize import normalize_request, request_key
from llm_testkit.recording import Recording, response_signature, summarize

MODES = ("modal", "sample")


class UnknownRequest(Exception):
    """The request has no recording. The message says what is nearest."""


class ReplaySet:
    def __init__(self, recordings: Iterable[Recording] = ()) -> None:
        # key -> (summary, {response signature -> [body, count]})
        self._entries: dict[str, tuple[str, dict[str, list]]] = {}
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
        for key, summary, responses in recording.items():
            _, merged = self._entries.setdefault(key, (summary, {}))
            for body, count in responses:
                # Same key in two recordings: the same response adds up.
                signature = response_signature(body)
                slot = merged.setdefault(signature, [body, 0])
                slot[1] += count

    def __len__(self) -> int:
        return len(self._entries)

    def respond(
        self, request: dict, mode: str = "modal", rng: random.Random | None = None
    ) -> dict:
        """The recorded response, or UnknownRequest."""
        key = request_key(request)
        found = self._entries.get(key)
        if found is None:
            raise UnknownRequest(self._explain(request, key))
        responses = list(found[1].values())
        if mode == "sample":
            rng = rng or random.Random()
            return rng.choices(responses, weights=[r[1] for r in responses])[0][0]
        best = responses[0]
        for candidate in responses[1:]:
            if candidate[1] > best[1]:
                best = candidate
        return best[0]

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
