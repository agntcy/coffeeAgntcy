# Copyright AGNTCY Contributors (https://github.com/agntcy)
# SPDX-License-Identifier: Apache-2.0

"""Serve mode of lungo for the UI tests against a kind cluster. Not a test: it
is skipped unless ``scripts/kind/serve.bash`` runs it.

Nothing is started here: the agents run in the cluster. ``serve.bash`` forwards
the services to the host and passes their URLs in ``UI_CLUSTER_URLS`` (JSON),
and the replay proxy of the cluster in ``UI_CLUSTER_REPLAY`` (JSON, optional).
This writes the ready file and waits for the stop, like ``test_serve.py``.
"""

import json
import os

import pytest
from llm_testkit.prompts import discover_prompts
from llm_testkit.serve import serve_request, wait_for_stop, write_ready

from tests.integration import _prompt_support as support
from tests.integration._cluster_serve import cluster_payload

REQUEST = serve_request()
GROUP = os.environ.get("UI_SERVE_GROUP", "auction")

pytestmark = pytest.mark.skipif(
    REQUEST is None or not os.environ.get("UI_CLUSTER_URLS"),
    reason="cluster serve mode: run scripts/kind/serve.bash",
)


def test_serve_cluster():
    prompts = [
        p for p in discover_prompts("lungo", support.AGENTS_ROOT) if p.group == GROUP
    ]
    replay = os.environ.get("UI_CLUSTER_REPLAY")
    write_ready(
        REQUEST.ready_file,
        cluster_payload(
            GROUP,
            json.loads(os.environ["UI_CLUSTER_URLS"]),
            os.environ.get("WORKFLOW_API_KEY") or "TheAnswerIs42",
            json.loads(replay) if replay else None,
            prompts,
        ),
    )
    reason = wait_for_stop(REQUEST.stop_file, REQUEST.parent_pid)
    print(f"serve ended: {reason}")
