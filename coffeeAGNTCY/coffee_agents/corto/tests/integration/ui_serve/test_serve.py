# Copyright AGNTCY Contributors (https://github.com/agntcy)
# SPDX-License-Identifier: Apache-2.0
"""Serve mode of corto for the UI tests. Not a test: it is skipped unless a
Node Playwright run asks for it with ``UI_SERVE_READY_FILE``.

It starts what the UI needs (the infrastructure through the session fixture,
the farm agent, the exchange supervisor as an HTTP server), writes the URLs and
the manifest of the served prompts to the ready file and waits until the
Node process says it is done. See ``llm_testkit/serve.py`` for the protocol.
"""

from pathlib import Path

import pytest
from llm_testkit.manifest import build_manifest
from llm_testkit.prompts import discover_prompts
from llm_testkit.serve import serve_request, wait_for_stop, write_ready

REQUEST = serve_request()

pytestmark = pytest.mark.skipif(
    REQUEST is None, reason="serve mode: set UI_SERVE_READY_FILE to run it"
)

# corto/tests/integration/ui_serve/<this file> -> coffee_agents
AGENTS_ROOT = Path(__file__).resolve().parents[4]
CASE_DIR = Path(__file__).resolve().parents[2] / "prompt_cases"

SLIM = {"DEFAULT_MESSAGE_TRANSPORT": "SLIM", "SLIM_SERVER": "127.0.0.1:46357"}


@pytest.mark.parametrize("transport_config", [pytest.param(SLIM, id="SLIM")], indirect=True)
@pytest.mark.agents(["farm"])
@pytest.mark.usefixtures("agents_up")
def test_serve(exchange_server, llm_replay_control):
    prompts = discover_prompts("corto", AGENTS_ROOT)
    write_ready(
        REQUEST.ready_file,
        {
            "project": "corto",
            "urls": {"exchange": exchange_server},
            # How the frontend finds the backend: the Node side passes it on as is.
            "frontend_env": {"VITE_EXCHANGE_APP_API_URL": exchange_server},
            # Where a browser test puts a recording in scope (a replay only).
            **({"replay_proxy": llm_replay_control} if llm_replay_control else {}),
            "prompts": build_manifest(prompts, CASE_DIR),
        },
    )
    reason = wait_for_stop(REQUEST.stop_file, REQUEST.parent_pid)
    print(f"serve ended: {reason}")
