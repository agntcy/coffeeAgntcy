"""Calibration and the stability gate of a prompt.

A prompt is stable only when at least ``min_pass_rate`` (95 percent) of its
recorded samples satisfy its expectations. The similarity threshold is not
guessed: it is the value that ``min_pass_rate`` of the samples reach.
"""

from __future__ import annotations

import json
import math
import re
from collections.abc import Callable
from dataclasses import dataclass, field
from pathlib import Path

DEFAULT_MIN_PASS_RATE = 0.95


@dataclass(frozen=True)
class Expectations:
    required_terms: list[str] = field(default_factory=list)
    forbidden_terms: list[str] = field(default_factory=list)
    min_similarity: float | None = None
    # Regular expressions that must each match somewhere in the answer, for
    # what terms cannot say (an amount with a unit).
    required_patterns: list[str] = field(default_factory=list)


@dataclass(frozen=True)
class Failure:
    index: int
    reason: str


@dataclass(frozen=True)
class Calibration:
    total: int
    passed: int
    failures: list[Failure]
    stable: bool
    similarity_threshold: float | None
    similarity_min: float | None

    @property
    def pass_rate(self) -> float:
        return self.passed / self.total

    @property
    def suggested_floor(self) -> float | None:
        """A similarity floor with margin: the lowest observed minus 0.05, rounded
        down to the nearest 0.05. Answers beyond the recorded samples exist (a
        run once scored 0.75 against an observed minimum of 0.77), so a floor
        right at the minimum would make the real model test flaky.
        """
        if self.similarity_min is None:
            return None
        steps = math.floor(round((self.similarity_min - 0.05) / 0.05, 9))
        return round(steps * 0.05, 2)


_EXPECTATION_KEYS = {
    "required_terms",
    "required_patterns",
    "forbidden_terms",
    "min_similarity",
    "similarity_references",
}
# Case metadata, not expectations: which agents the case needs and which
# prompts to send first (a sequence). See load_case_meta.
_META_KEYS = {"agents", "after", "statuses"}


@dataclass(frozen=True)
class CaseMeta:
    agents: list[str] = field(default_factory=list)
    after: list[str] = field(default_factory=list)
    # HTTP statuses that are expected outcomes: a refused order answers with an
    # error status, and that answer is what the case checks.
    statuses: list[int] = field(default_factory=lambda: [200])


def load_case_meta(path: Path) -> CaseMeta:
    """The agents a case needs and the prompt ids to send before it."""
    raw = json.loads(Path(path).read_text(encoding="utf-8"))
    values = {}
    for key in ("agents", "after"):
        value = raw.get(key, [])
        if not isinstance(value, list) or not all(isinstance(v, str) for v in value):
            raise ValueError(f"{path}: '{key}' must be a list of names")
        values[key] = value
    statuses = raw.get("statuses", [200])
    if (
        not isinstance(statuses, list)
        or not statuses
        or not all(isinstance(s, int) and not isinstance(s, bool) and 100 <= s <= 599 for s in statuses)
    ):
        raise ValueError(f"{path}: 'statuses' must be a non-empty list of HTTP status codes")
    return CaseMeta(agents=values["agents"], after=values["after"], statuses=statuses)


def load_expectations(path: Path) -> tuple[Expectations, list[str]]:
    """Read a case file: the expectations and the similarity references."""
    raw = json.loads(Path(path).read_text(encoding="utf-8"))
    allowed = _EXPECTATION_KEYS | _META_KEYS
    unknown = sorted(set(raw) - allowed)
    if unknown:
        raise ValueError(
            f"{path}: unknown key(s) {', '.join(unknown)}; "
            f"expected only {', '.join(sorted(allowed))}"
        )
    patterns = raw.get("required_patterns", [])
    for pattern in patterns:
        try:
            re.compile(pattern)
        except re.error as error:
            raise ValueError(
                f"{path}: required_patterns has an invalid pattern {pattern!r}: {error}"
            ) from error
    expectations = Expectations(
        required_terms=raw.get("required_terms", []),
        required_patterns=patterns,
        forbidden_terms=raw.get("forbidden_terms", []),
        min_similarity=raw.get("min_similarity"),
    )
    return expectations, raw.get("similarity_references", [])


def check_answer(
    text: str, expectations: Expectations, score: float | None = None
) -> str | None:
    """Why an answer fails its expectations, or None when it satisfies them."""
    lowered = text.lower()
    for term in expectations.required_terms:
        if term.lower() not in lowered:
            return f"missing required term {term!r}"
    for pattern in expectations.required_patterns:
        if not re.search(pattern, text, re.IGNORECASE):
            return f"no match for required pattern {pattern!r}"
    for term in expectations.forbidden_terms:
        if term.lower() in lowered:
            return f"contains forbidden term {term!r}"
    if (
        expectations.min_similarity is not None
        and score is not None
        and score < expectations.min_similarity
    ):
        return f"similarity {score:.2f} below {expectations.min_similarity:.2f}"
    return None


def calibrate(
    samples: list[str],
    expectations: Expectations,
    similarity: Callable[[str], float] | None = None,
    min_pass_rate: float = DEFAULT_MIN_PASS_RATE,
) -> Calibration:
    if not samples:
        raise ValueError("calibration needs at least one recorded sample (samples is empty)")

    scores = [similarity(s) for s in samples] if similarity else [None] * len(samples)
    failures = []
    for index, (text, score) in enumerate(zip(samples, scores)):
        reason = check_answer(text, expectations, score)
        if reason:
            failures.append(Failure(index, reason))

    passed = len(samples) - len(failures)
    needed = math.ceil(min_pass_rate * len(samples) - 1e-9)

    threshold = None
    if similarity:
        ordered = sorted(scores)
        skip = math.floor(round(len(ordered) * (1 - min_pass_rate), 9))
        threshold = ordered[skip]

    return Calibration(
        total=len(samples),
        passed=passed,
        failures=failures,
        stable=passed >= needed,
        similarity_threshold=threshold,
        similarity_min=min(scores) if similarity else None,
    )
