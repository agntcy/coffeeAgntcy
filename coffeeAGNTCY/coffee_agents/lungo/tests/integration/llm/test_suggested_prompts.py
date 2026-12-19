# Copyright AGNTCY Contributors (https://github.com/agntcy)
# SPDX-License-Identifier: Apache-2.0

"""Every suggested prompt of lungo, and the other prompts its tests own, sent
through the whole backend.

The suggested prompts are read from the files the supervisors serve, never
copied. A case may own a prompt that is not suggested (an order that is refused,
a stream, a stubbed failure, a pattern chat). A prompt takes part once it has a case file (``tests/prompt_cases/<prompt id>.json``)
with its expectations, the agents it needs and the prompts to send before it
(a sequence). Each prompt is sent through its supervisor with those agents
running as local processes, over the transports of its group.

Runs against the real model (marker ``llm``, added by the plugin), or, while
recording with ``--llm-record N``, through the recording proxy. See
``llm_testkit/README.md`` and the skill ``recording-prompt-responses``.
"""

import logging

import pytest
from llm_testkit.calibrate import check_answer, load_expectations
from llm_testkit.retry import retry_budget_problem, run_sample_with_retries

from tests.integration import _prompt_support as support
from tests.integration._auction_helpers import best_similarity

logger = logging.getLogger(__name__)

def _marks(prompt):
    """The agents of the case, and the stubs it asks for (a failing weather service)."""
    meta = support.meta_for(prompt)
    marks = [pytest.mark.agents(meta.agents)]
    marks += [getattr(pytest.mark, name)(value) for name, value in meta.markers.items()]
    return marks


CASES = [
    pytest.param(
        prompt,
        transport.values[0],
        variant,
        marks=_marks(prompt),
        id="-".join(
            part for part in (prompt.prompt_id, transport.id, variant) if part
        ),
    )
    for prompt in support.covered_prompts()
    for transport in support.GROUPS[prompt.group].transports
    # The case as it is, and each other way to send it (a stream).
    for variant in (None, *support.meta_for(prompt).variants)
]


@pytest.mark.prompt_e2e
@pytest.mark.parametrize(
    ("prompt", "transport_config", "variant"), CASES, indirect=["transport_config"]
)
class TestSuggestedPrompts:
    @pytest.fixture(autouse=True)
    def _skip_before_starting_agents(
        self, transport_config, prompt, variant, llm_recorder
    ):
        # Autouse fixtures are set up before agents_up, so a skipped run does
        # not start the agents at all.
        reason = support.skip_reason(
            support.GROUPS[prompt.group],
            transport_config["DEFAULT_MESSAGE_TRANSPORT"],
            llm_recorder.active,
            [p.prompt_id for p in support.successors_of(prompt)],
            support.unrecorded_variant(prompt, variant),
        )
        if reason:
            pytest.skip(reason)

    @pytest.fixture(autouse=True)
    def _start_group_services(self, request, prompt, _skip_before_starting_agents):
        # Whatever the group needs besides agents (the recruiter's directory
        # stack), started after the skip decision and before the agents.
        for name in support.GROUPS[prompt.group].services:
            request.getfixturevalue(name)

    @pytest.mark.usefixtures("agents_up")
    def test_prompt(
        self,
        request,
        transport_config,
        prompt,
        variant,
        llm_recorder,
        llm_samples,
        llm_retries,
        llm_max_retry_rate,
    ):
        group = support.GROUPS[prompt.group]
        transport = transport_config["DEFAULT_MESSAGE_TRANSPORT"]
        expectations, references = load_expectations(support.case_file(prompt))
        earlier = support.sequence_before(prompt)
        statuses = support.statuses_for(prompt)
        client = request.getfixturevalue(group.client_fixture)
        logger.info(
            "prompt %s over %s, after %d prompt(s)",
            prompt.prompt_id,
            transport,
            len(earlier),
        )

        recorded_variant = None if support.unrecorded_variant(prompt, variant) else variant
        llm_recorder.begin(support.recording_id(prompt, recorded_variant))
        problems = []
        retried = 0
        for sample in range(llm_samples):
            llm_recorder.set_sample(sample)
            session = (
                support.session_id_for(prompt, sample) if group.uses_sessions else None
            )

            def attempt():
                result = support.run_sample(
                    group,
                    client,
                    prompt,
                    statuses,
                    earlier,
                    llm_recorder,
                    session,
                    variant,
                )
                if result.answer is None or result.answer.problems:
                    found = result.problems or result.answer.problems
                    return [f"sample {sample}: {p}" for p in found]
                answer = result.answer
                llm_recorder.add_final(answer.text)
                score = (
                    best_similarity(answer.text, references) if references else None
                )
                problem = check_answer(answer.text, expectations, score)
                if problem:
                    return [
                        f"sample {sample}: {problem} (similarity {score}): "
                        f"{answer.text!r}"
                    ]
                return []

            found, attempts = run_sample_with_retries(llm_recorder, attempt, llm_retries)
            problems += found
            retried += attempts > 1
        budget = retry_budget_problem(retried, llm_samples, llm_max_retry_rate)
        if budget:
            problems.append(budget)
        assert not problems, f"{prompt.prompt_id}: " + "; ".join(problems)
