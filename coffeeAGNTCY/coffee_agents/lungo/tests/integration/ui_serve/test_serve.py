# Copyright AGNTCY Contributors (https://github.com/agntcy)
# SPDX-License-Identifier: Apache-2.0

"""Serve mode of lungo for the UI tests. Not a test: it is skipped unless a
Node Playwright run asks for it with ``UI_SERVE_READY_FILE``.

It serves one group (``UI_SERVE_GROUP``, default ``auction``): the agents its
covered prompts need, the other services of the group (the recruiter's
directory stack), the supervisor of the group and the agentic workflows API as
HTTP servers. It writes their URLs, the variables the frontend needs and the
manifest of the served prompts to the ready file and waits until the Node
process says it is done. See ``llm_testkit/serve.py`` for the protocol.
"""

import os

import pytest
from llm_testkit.manifest import build_manifest
from llm_testkit.prompts import discover_prompts
from llm_testkit.serve import serve_request, wait_for_stop, write_ready

from tests.integration import _prompt_support as support

REQUEST = serve_request()
GROUP = os.environ.get("UI_SERVE_GROUP", "auction")

pytestmark = pytest.mark.skipif(
    REQUEST is None, reason="serve mode: set UI_SERVE_READY_FILE to run it"
)

SLIM = {
    "DEFAULT_MESSAGE_TRANSPORT": "SLIM",
    "TRANSPORT_SERVER_ENDPOINT": "http://127.0.0.1:46357",
}


@pytest.fixture(autouse=True)
def _group_services(request, monkeypatch):
    # The page sends no session id, so without this every page load of the run
    # would join one conversation (see agents/supervisors/recruiter/main.py).
    monkeypatch.setenv("RECRUITER_SESSION_WHEN_MISSING", "new")
    # What the group needs besides agents, started before them (autouse fixtures
    # are set up before agents_up).
    for name in support.GROUPS[GROUP].services:
        request.getfixturevalue(name)


@pytest.mark.parametrize(
    "transport_config", [pytest.param(SLIM, id="SLIM")], indirect=True
)
@pytest.mark.agents(support.agents_to_serve(GROUP))
@pytest.mark.usefixtures("agents_up")
def test_serve(ui_servers, llm_replay_control):
    prompts = [
        p for p in discover_prompts("lungo", support.AGENTS_ROOT) if p.group == GROUP
    ]
    write_ready(
        REQUEST.ready_file,
        {
            "project": "lungo",
            "group": GROUP,
            "urls": ui_servers["urls"],
            "frontend_env": ui_servers["frontend_env"],
            # Where a browser test puts a recording in scope (a replay only).
            **({"replay_proxy": llm_replay_control} if llm_replay_control else {}),
            "prompts": build_manifest(prompts, support.CASE_DIR),
        },
    )
    reason = wait_for_stop(REQUEST.stop_file, REQUEST.parent_pid)
    print(f"serve ended: {reason}")
