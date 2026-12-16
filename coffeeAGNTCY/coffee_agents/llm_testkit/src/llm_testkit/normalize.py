"""Normalization of model requests.

Record and replay share this one function, so a request matches its
recording exactly when it is the same conversation: same model, messages,
tools and output format. Volatile parts (stream flags, user metadata, ids,
timestamps) are removed, and tool call ids are replaced by their position.
"""

from __future__ import annotations

import copy
import hashlib
import json
import re

_UUID = re.compile(
    r"[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}"
)
# A bare 32 character hex id, as uuid4().hex makes. Exactly 32: a longer hex run
# (a git hash) is not an id and stays as it is.
_HEX_ID = re.compile(r"(?<![0-9a-fA-F])[0-9a-fA-F]{32}(?![0-9a-fA-F])")
_TIMESTAMP = re.compile(
    r"\d{4}-\d{2}-\d{2}[T ]\d{2}:\d{2}:\d{2}(?:\.\d+)?(?:Z|[+-]\d{2}:?\d{2})?"
)

# Fields that identify a request. Everything else (stream, stream_options,
# user, metadata, sampling parameters) does not change what is asked.
_IDENTITY_FIELDS = ("tools", "functions", "tool_choice", "response_format")


def scrub_text(text: str) -> str:
    text = _UUID.sub("<uuid>", text)
    text = _HEX_ID.sub("<hexid>", text)
    return _TIMESTAMP.sub("<timestamp>", text)


def _scrub(value):
    if isinstance(value, str):
        return scrub_text(value)
    if isinstance(value, list):
        return [_scrub(v) for v in value]
    if isinstance(value, dict):
        return {k: _scrub(v) for k, v in value.items()}
    return value


def normalize_request(body: dict) -> dict:
    ids: dict[str, str] = {}

    def position(raw_id: str) -> str:
        return ids.setdefault(raw_id, f"call_{len(ids)}")

    messages = []
    for message in body.get("messages", []):
        message = copy.deepcopy(message)
        for call in message.get("tool_calls") or []:
            if call.get("id") is not None:
                call["id"] = position(call["id"])
        if message.get("tool_call_id") is not None:
            message["tool_call_id"] = position(message["tool_call_id"])
        messages.append(_scrub(message))

    out: dict = {"model": body.get("model"), "messages": messages}
    for field in _IDENTITY_FIELDS:
        if field in body:
            out[field] = _scrub(body[field])
    return out


def request_key(body: dict) -> str:
    canonical = json.dumps(
        normalize_request(body), sort_keys=True, separators=(",", ":")
    )
    return hashlib.sha256(canonical.encode("utf-8")).hexdigest()


def shape_key(body: dict) -> str:
    """Identity of a request without what the agents themselves produced.

    Same model, system and user messages, tools and output format, but of the
    other messages only their roles. An agent that waits for several answers
    puts them into its next request in the order they arrived, which varies
    from run to run, so such a request has no exact recording in a replay that
    answers faster or slower than the real model did. The shape is the
    fallback that finds the requests it could have been.
    """
    normalized = normalize_request(body)
    normalized["messages"] = [
        m if m.get("role") in ("system", "user") else {"role": m.get("role")}
        for m in normalized["messages"]
    ]
    canonical = json.dumps(normalized, sort_keys=True, separators=(",", ":"))
    return hashlib.sha256(canonical.encode("utf-8")).hexdigest()
