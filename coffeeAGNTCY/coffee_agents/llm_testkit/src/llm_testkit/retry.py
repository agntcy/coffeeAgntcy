"""Retrying a sample whose answer failed, and the budget of retries.

The real model fails a prompt now and then on its own (1 to 3 samples in 100).
A failing sample is tried again, up to ``DEFAULT_RETRIES`` times, and the
traffic of a failed attempt is never recorded, so a recording holds only
answers that satisfy their case. A retry is never silent: the run fails when
more than ``DEFAULT_MAX_RETRY_RATE`` of its samples (and more than one) needed one, so a regression
that fails often cannot hide behind the retries.

Retries are for a real model or a recording run. A replay answers the same
every time, so retrying it changes nothing.
"""

from __future__ import annotations

import logging
import os
from collections.abc import Callable

logger = logging.getLogger(__name__)

DEFAULT_RETRIES = 1
DEFAULT_MAX_RETRY_RATE = 0.10
RETRIES_VARIABLE = "LLM_SAMPLE_RETRIES"
MAX_RATE_VARIABLE = "LLM_MAX_RETRY_RATE"


def configured_retries(replaying: bool) -> int:
    """The retries per sample: none in a replay, else the variable or the default."""
    if replaying:
        return 0
    return max(int(os.environ.get(RETRIES_VARIABLE, DEFAULT_RETRIES)), 0)


def configured_max_retry_rate() -> float:
    return float(os.environ.get(MAX_RATE_VARIABLE, DEFAULT_MAX_RETRY_RATE))


def run_sample_with_retries(
    recorder, attempt: Callable[[], list[str]], retries: int
) -> tuple[list[str], int]:
    """Run ``attempt`` (it returns its problems) until it has none.

    Every attempt is held by the recorder and kept only when it succeeds.
    Returns the problems of the last attempt, and how many attempts were made.
    """
    problems: list[str] = []
    for number in range(1, retries + 2):
        recorder.begin_attempt()
        problems = attempt()
        if not problems:
            recorder.commit_attempt()
            return [], number
        recorder.discard_attempt()
        if number <= retries:
            logger.warning(
                "attempt %d of %d failed, trying again: %s",
                number,
                retries + 1,
                "; ".join(problems),
            )
    return problems, retries + 1


def retry_budget_problem(retried: int, samples: int, max_rate: float) -> str | None:
    """Why the retries were too many, or None when they were within the budget.

    One retried sample is always allowed, so a run of a single sample (the real
    model, not recording) is not failed by the one retry that fixed it.
    """
    if samples and retried > max(1, max_rate * samples):
        return (
            f"{retried} of {samples} samples needed a retry, more than the "
            f"{max_rate:.0%} the run allows: the prompt is not stable"
        )
    return None
