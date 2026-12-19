# Copyright AGNTCY Contributors (https://github.com/agntcy)
# SPDX-License-Identifier: Apache-2.0
"""Every suggested prompt a lungo supervisor serves has a case and a recording,
or is on the pending list. No model is called.

A served prompt needs, in ``tests/``: its case ``prompt_cases/<id>.json``
(expectations, the agents it needs, the prompts to send first) and its
recording ``recordings/<id>.json`` of 100 samples. Until then it is listed in
``prompt_cases/PENDING.txt``, and its commit removes it from there. Files for
a prompt that is no longer served are flagged, so a changed prompt text does
not leave a stale file behind.
"""

import pytest
from llm_testkit.calibrate import load_case_meta, load_expectations
from llm_testkit.recording import Recording

from tests.integration import _prompt_support as support

PENDING = support.pending_ids()
COVERED = [p for p in support.case_prompts() if support.case_file(p).exists()]
UNCOVERED = [p for p in support.ALL_PROMPTS if not support.case_file(p).exists()]


def test_the_served_prompts_are_found():
    assert len(support.ALL_PROMPTS) == 18


@pytest.mark.parametrize("prompt", UNCOVERED, ids=lambda p: p.prompt_id)
def test_a_prompt_without_a_case_is_on_the_pending_list(prompt):
    assert prompt.prompt_id in PENDING, (
        f"no case for {prompt.prompt_id} ({prompt.text[:60]!r}): add "
        f"tests/prompt_cases/{prompt.prompt_id}.json, or list it in PENDING.txt"
    )


def test_the_pending_list_names_only_served_prompts_without_a_case():
    served = {p.prompt_id for p in support.ALL_PROMPTS}
    unknown = sorted(set(PENDING) - served)
    covered = sorted(set(PENDING) & {p.prompt_id for p in COVERED})

    assert not unknown, f"PENDING.txt lists prompts that are not served: {unknown}"
    assert not covered, f"PENDING.txt lists prompts that have a case now: {covered}"
    assert len(PENDING) == len(set(PENDING)), "PENDING.txt lists a prompt twice"


@pytest.mark.parametrize("prompt", COVERED, ids=lambda p: p.prompt_id)
def test_a_covered_prompt_has_a_valid_case(prompt):
    path = support.case_file(prompt)

    expectations, _ = load_expectations(path)
    meta = load_case_meta(path)

    assert expectations.required_terms or expectations.required_patterns, (
        "a case needs at least one required term or pattern"
    )
    assert meta.agents or prompt.group == "patterns", "a case lists the agents it needs"
    assert prompt.group in support.GROUPS, (
        f"the harness has no runner for the {prompt.group} group yet"
    )
    support.sequence_before(prompt)  # raises for an unknown prompt in 'after'


@pytest.mark.parametrize("prompt", COVERED, ids=lambda p: p.prompt_id)
def test_a_covered_prompt_has_a_recording_of_at_least_95_samples(prompt):
    path = support.recording_file(prompt)

    assert path.exists(), (
        f"no recording for {prompt.prompt_id}: run task llm:record -- lungo {prompt.prompt_id}"
    )
    recording = Recording.load(path)
    assert recording.prompt_id == prompt.prompt_id
    # 100 are recorded; a sample in which the real model failed on its own is not
    # scored, and 95 percent is what a prompt needs to be stable.
    assert len(recording.finals) >= 95


RECORDED_VARIANTS = [
    (p, name)
    for p in COVERED
    for name in support.meta_for(p).variants
    if support.meta_for(p).variant_is_recorded(name)
]


@pytest.mark.parametrize(
    ("prompt", "variant"), RECORDED_VARIANTS, ids=lambda v: getattr(v, "prompt_id", v)
)
def test_a_variant_that_asks_the_model_something_else_has_a_recording_of_its_own(
    prompt, variant
):
    path = support.recording_file(prompt, variant)

    assert path.exists(), (
        f"no recording for the {variant} variant of {prompt.prompt_id}: "
        f"run task llm:record -- lungo {prompt.prompt_id}"
    )
    recording = Recording.load(path)
    assert recording.prompt_id == support.recording_id(prompt, variant)
    assert len(recording.finals) >= 95


def test_no_case_or_recording_is_left_without_a_served_prompt():
    served = {p.prompt_id for p in support.case_prompts()} | {
        support.recording_id(p, name) for p, name in RECORDED_VARIANTS
    }
    stale = sorted(
        f"{directory.name}/{path.name}"
        for directory in (support.CASE_DIR, support.RECORDING_DIR)
        if directory.exists()
        for path in directory.glob("*.json")
        if path.stem not in served
    )

    assert not stale, f"files for prompts that are not served any more: {stale}"
