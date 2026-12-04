# Copyright AGNTCY Contributors (https://github.com/agntcy)
# SPDX-License-Identifier: Apache-2.0

"""Every suggested prompt of lungo, sent through the whole backend.

The prompts are read from the files the supervisors serve, never copied. A
prompt takes part once it has a case file (``tests/prompt_cases/<prompt id>.json``)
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

from tests.integration import _prompt_support as support
from tests.integration._auction_helpers import best_similarity

logger = logging.getLogger(__name__)

CASES = [
    pytest.param(
        prompt,
        transport.values[0],
        marks=pytest.mark.agents(support.agents_for(prompt)),
        id=f"{prompt.prompt_id}-{transport.id}",
    )
    for prompt in support.covered_prompts()
    for transport in support.GROUPS[prompt.group].transports
]


@pytest.mark.prompt_e2e
@pytest.mark.parametrize(
    ("prompt", "transport_config"), CASES, indirect=["transport_config"]
)
class TestSuggestedPrompts:
    @pytest.fixture(autouse=True)
    def _skip_before_starting_agents(
        self, transport_config, prompt, llm_backend, llm_recorder
    ):
        # Autouse fixtures are set up before agents_up, so a skipped run does
        # not start the agents at all.
        reason = support.skip_reason(
            support.GROUPS[prompt.group],
            transport_config["DEFAULT_MESSAGE_TRANSPORT"],
            llm_recorder.active,
            llm_backend.mode,
            [p.prompt_id for p in support.successors_of(prompt)],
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
        llm_recorder,
        llm_samples,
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

        llm_recorder.begin(prompt.prompt_id)
        problems = []
        for sample in range(llm_samples):
            session = (
                support.session_id_for(prompt, sample) if group.uses_sessions else None
            )
            result = support.run_sample(
                group, client, prompt, statuses, earlier, llm_recorder, session
            )
            if result.answer is None or result.answer.problems:
                found = result.problems or result.answer.problems
                problems += [f"sample {sample}: {p}" for p in found]
                continue
            answer = result.answer
            llm_recorder.add_final(answer.text)
            score = best_similarity(answer.text, references) if references else None
            problem = check_answer(answer.text, expectations, score)
            if problem:
                problems.append(
                    f"sample {sample}: {problem} (similarity {score}): {answer.text!r}"
                )
        assert not problems, f"{prompt.prompt_id}: " + "; ".join(problems)
