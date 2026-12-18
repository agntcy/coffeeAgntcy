# Copyright AGNTCY Contributors (https://github.com/agntcy)
# SPDX-License-Identifier: Apache-2.0
"""Every suggested prompt of corto, sent through the whole backend.

The prompts are read from the file the exchange serves
(``exchange/suggested_prompts.json``), never copied. A prompt takes part once
it has a case file ``tests/prompt_cases/<prompt id>.json`` that holds only its
expectations. Each prompt is sent to the exchange supervisor over SLIM and
NATS, with the real farm agent behind it.

Runs against the real model (marker ``llm``, added by the plugin), or, while
recording with ``--llm-record N``, through the recording proxy. See
``llm_testkit/README.md`` and the skill ``recording-prompt-responses``.
"""

import logging
from pathlib import Path

import pytest
from llm_support import TRANSPORT_MATRIX, best_similarity
from llm_testkit.calibrate import check_answer, load_expectations
from llm_testkit.prompts import discover_prompts
from llm_testkit.retry import retry_budget_problem, run_sample_with_retries

logger = logging.getLogger(__name__)

# corto/tests/integration/llm/<this file> -> coffee_agents
AGENTS_ROOT = Path(__file__).resolve().parents[4]
CASE_DIR = Path(__file__).resolve().parents[2] / "prompt_cases"

PROMPTS = [
    p
    for p in discover_prompts("corto", AGENTS_ROOT)
    if (CASE_DIR / f"{p.prompt_id}.json").exists()
]


@pytest.mark.prompt_e2e
@pytest.mark.parametrize("transport_config", TRANSPORT_MATRIX, indirect=True)
@pytest.mark.parametrize("prompt", PROMPTS, ids=[p.prompt_id for p in PROMPTS])
class TestSuggestedPrompts:
    @pytest.mark.agents(["farm"])
    @pytest.mark.usefixtures("agents_up")
    def test_prompt(
        self,
        supervisor_client,
        transport_config,
        prompt,
        sommelier_model,
        llm_recorder,
        llm_samples,
        llm_retries,
        llm_max_retry_rate,
    ):
        transport = transport_config["DEFAULT_MESSAGE_TRANSPORT"]
        if llm_recorder.active and transport != "SLIM":
            pytest.skip("recorded once, over SLIM: the model requests do not depend on it")

        expectations, references = load_expectations(CASE_DIR / f"{prompt.prompt_id}.json")
        logger.info("prompt %s over %s", prompt.prompt_id, transport)

        llm_recorder.begin(prompt.prompt_id)
        problems = []
        retried = 0
        for sample in range(llm_samples):
            llm_recorder.set_sample(sample)

            def attempt():
                response = supervisor_client.post(
                    "/agent/prompt", json={"prompt": prompt.text}
                )
                if response.status_code != 200 or "response" not in response.json():
                    return [f"sample {sample}: HTTP {response.status_code}"]
                answer = response.json()["response"]
                llm_recorder.add_final(answer)
                score = (
                    best_similarity(answer, references, sommelier_model)
                    if references
                    else None
                )
                problem = check_answer(answer, expectations, score)
                if problem:
                    return [f"sample {sample}: {problem} (similarity {score}): {answer!r}"]
                return []

            found, attempts = run_sample_with_retries(llm_recorder, attempt, llm_retries)
            problems += found
            retried += attempts > 1
        budget = retry_budget_problem(retried, llm_samples, llm_max_retry_rate)
        if budget:
            problems.append(budget)
        assert not problems, f"{prompt.prompt_id}: " + "; ".join(problems)
