"""Recordings: the distinct responses to each model request, with probabilities.

A recording is one JSON file per prompt. For every normalized request it
keeps each distinct response once, with the number of times it occurred.
The file is sorted and ends with a newline, so a re-recording gives a
reviewable diff.
"""

from __future__ import annotations

import hashlib
import json
import random
import re
from dataclasses import dataclass, field
from pathlib import Path

from llm_testkit.normalize import normalize_request, request_key, scrub_text, shape_key

REDACTED = "<redacted>"

# Shapes of credentials that must never reach a committed file.
_BEARER = re.compile(r"(?i)(bearer\s+)[A-Za-z0-9._~+/=-]+")
_API_KEY = re.compile(r"\bsk-[A-Za-z0-9_-]{16,}")

_VOLATILE_RESPONSE_FIELDS = ("id", "created", "system_fingerprint")


def scrub_secrets(value, secrets):
    """Replace every known secret value, and credential shapes, in a JSON value."""
    known = [s for s in secrets if s]

    def walk(item):
        if isinstance(item, str):
            for secret in known:
                item = item.replace(secret, REDACTED)
            item = _BEARER.sub(lambda m: m.group(1) + REDACTED, item)
            return _API_KEY.sub(REDACTED, item)
        if isinstance(item, list):
            return [walk(v) for v in item]
        if isinstance(item, dict):
            return {k: walk(v) for k, v in item.items()}
        return item

    return walk(value)


def _stable_response(body: dict) -> dict:
    return {k: v for k, v in body.items() if k not in _VOLATILE_RESPONSE_FIELDS}


def response_signature(body: dict) -> str:
    """Identity of a response: what it says, not when or under which id."""
    parts = []
    for choice in body.get("choices", []):
        message = dict(choice.get("message") or {})
        calls = []
        for call in message.get("tool_calls") or []:
            calls.append(
                {
                    "name": (call.get("function") or {}).get("name"),
                    "arguments": (call.get("function") or {}).get("arguments"),
                }
            )
        parts.append(
            {
                "content": message.get("content"),
                "tool_calls": calls,
                "finish_reason": choice.get("finish_reason"),
            }
        )
    canonical = json.dumps(parts, sort_keys=True, separators=(",", ":"))
    return hashlib.sha256(canonical.encode("utf-8")).hexdigest()


def summarize(request: dict) -> str:
    users = [
        m.get("content")
        for m in request.get("messages", [])
        if m.get("role") == "user" and isinstance(m.get("content"), str)
    ]
    last = scrub_text(users[-1])[:120] if users else ""
    return f"{len(request.get('messages', []))} messages, last user: {last}"


@dataclass
class _Response:
    body: dict
    count: int = 0
    # The samples (0 based, as the test numbers them) in which this response
    # was given, or None for a recording made before samples were tagged. It is
    # what lets a replay stay inside one recorded sample: a later request
    # contains the earlier answers of the same sample.
    samples: set[int] | None = None


@dataclass
class _Entry:
    summary: str
    shape: str | None = None  # None: recorded before shapes existed
    responses: dict[str, _Response] = field(default_factory=dict)


class Recording:
    def __init__(self, prompt_id: str, secrets=()):
        self.prompt_id = prompt_id
        self.secrets = list(secrets)
        self.finals: list[str] = []
        # The model name the requests carried: it is part of every request key,
        # so a replay has to ask for the same one.
        self.model: str | None = None
        self._entries: dict[str, _Entry] = {}

    def add(self, request: dict, response: dict, sample: int | None = None) -> None:
        model = request.get("model")
        if self.model is not None and model != self.model:
            raise ValueError(
                f"recording {self.prompt_id} mixes models {self.model!r} and {model!r}"
            )
        self.model = model
        key = request_key(request)
        entry = self._entries.setdefault(
            key, _Entry(summarize(normalize_request(request)), shape_key(request))
        )
        signature = response_signature(response)
        recorded = entry.responses.setdefault(
            signature, _Response(_stable_response(response))
        )
        recorded.count += 1
        if sample is not None:
            if recorded.samples is None:
                recorded.samples = set()
            recorded.samples.add(sample)

    def add_final(self, text: str) -> None:
        """The final answer of one sample, used to score the sample."""
        self.finals.append(text)

    def _responses(self, request: dict) -> list[_Response]:
        entry = self._entries.get(request_key(request))
        return list(entry.responses.values()) if entry else []

    def modal(self, request: dict) -> dict | None:
        """Most probable response, ties broken by first seen."""
        responses = self._responses(request)
        if not responses:
            return None
        best = responses[0]
        for candidate in responses[1:]:
            if candidate.count > best.count:
                best = candidate
        return best.body

    def sample(self, request: dict, rng: random.Random) -> dict | None:
        responses = self._responses(request)
        if not responses:
            return None
        chosen = rng.choices(responses, weights=[r.count for r in responses])[0]
        return chosen.body

    def items(
        self,
    ) -> list[tuple[str, str, list[tuple[dict, int, frozenset[int] | None]]]]:
        """Every entry as (request key, request summary, [(body, count, samples)])."""
        return [
            (
                key,
                entry.summary,
                [
                    (r.body, r.count, None if r.samples is None else frozenset(r.samples))
                    for r in entry.responses.values()
                ],
            )
            for key, entry in self._entries.items()
        ]

    def shapes(self) -> dict[str, str]:
        """Request key -> shape key, of the entries that have one."""
        return {k: e.shape for k, e in self._entries.items() if e.shape}

    def to_dict(self) -> dict:
        entries = []
        for key in sorted(self._entries):
            entry = self._entries[key]
            total = sum(r.count for r in entry.responses.values())
            entries.append(
                {
                    "request_key": key,
                    "request_summary": entry.summary,
                    **({} if entry.shape is None else {"shape_key": entry.shape}),
                    "responses": [
                        {
                            "body": r.body,
                            "count": r.count,
                            "probability": r.count / total,
                            **({} if r.samples is None else {"samples": sorted(r.samples)}),
                        }
                        for r in entry.responses.values()
                    ],
                }
            )
        counted: dict[str, int] = {}
        for text in self.finals:
            counted[text] = counted.get(text, 0) + 1
        return {
            "prompt_id": self.prompt_id,
            "model": self.model,
            "samples": len(self.finals),
            "finals": [{"text": t, "count": c} for t, c in counted.items()],
            "entries": entries,
        }

    def save(self, path: Path) -> None:
        data = scrub_secrets(self.to_dict(), self.secrets)
        text = json.dumps(data, indent=2, sort_keys=True, ensure_ascii=True) + "\n"
        Path(path).parent.mkdir(parents=True, exist_ok=True)
        Path(path).write_text(text, encoding="utf-8")

    @classmethod
    def load(cls, path: Path) -> "Recording":
        data = json.loads(Path(path).read_text(encoding="utf-8"))
        rec = cls(data["prompt_id"])
        rec.model = data.get("model")
        for final in data.get("finals", []):
            rec.finals += [final["text"]] * final["count"]
        for entry in data["entries"]:
            loaded = _Entry(entry["request_summary"], entry.get("shape_key"))
            for response in entry["responses"]:
                tagged = response.get("samples")
                loaded.responses[response_signature(response["body"])] = _Response(
                    response["body"],
                    response["count"],
                    None if tagged is None else set(tagged),
                )
            rec._entries[entry["request_key"]] = loaded
        return rec
