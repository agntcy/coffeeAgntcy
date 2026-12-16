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
    @pytest.mark.usefixtures("agents_up")
    def test_prompt(
        self,
        request,
        transport_config,
        prompt,
        llm_backend,
        llm_recorder,
        llm_samples,
    ):
        group = support.GROUPS[prompt.group]
        transport = transport_config["DEFAULT_MESSAGE_TRANSPORT"]
        if llm_recorder.active and transport != group.record_transport:
            pytest.skip(
                f"recorded once, over {group.record_transport}: "
                "the model requests do not depend on the transport"
            )
        if llm_backend.mode == "fake":
            pytest.skip(
                "replay through the fake proxy arrives with task 7 of the change"
            )

        expectations, references = load_expectations(support.case_file(prompt))
        earlier = support.sequence_before(prompt)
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
            for before in earlier:
                support.GROUPS[before.group].run(client, before)
            answer = group.run(client, prompt)
            if answer.problems:
                problems += [f"sample {sample}: {p}" for p in answer.problems]
                continue
            llm_recorder.add_final(answer.text)
            score = best_similarity(answer.text, references) if references else None
            problem = check_answer(answer.text, expectations, score)
            if problem:
                problems.append(
                    f"sample {sample}: {problem} (similarity {score}): {answer.text!r}"
                )
        assert not problems, f"{prompt.prompt_id}: " + "; ".join(problems)
