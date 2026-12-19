# Copyright AGNTCY Contributors (https://github.com/agntcy)
# SPDX-License-Identifier: Apache-2.0

"""The ready file of the serve run of a kind cluster (see ``ui_serve``): the
same fields as the serve run on the host, but the URLs are those of the port
forwards to the services of the cluster."""

from __future__ import annotations

import os
from typing import Any

from llm_testkit.manifest import build_manifest

from tests.integration import _prompt_support as support


def in_cluster_mode() -> bool:
    """Whether the services run in a kind cluster that ``serve.bash`` forwards."""
    return bool(os.environ.get("UI_CLUSTER_URLS"))


def cluster_payload(
    group_name: str,
    urls: dict[str, str],
    key: str,
    replay: dict[str, str] | None,
    prompts: list,
) -> dict[str, Any]:
    group = support.GROUPS[group_name]
    return {
        "project": "lungo",
        "group": group_name,
        "urls": urls,
        "frontend_env": {
            group.frontend_env: urls[group_name],
            "VITE_AGENTIC_WORKFLOWS_API_URL": urls["agentic_workflows"],
            "VITE_AGENTIC_WORKFLOWS_API_KEY": key,
        },
        **({"replay_proxy": replay} if replay else {}),
        "prompts": build_manifest(prompts, support.CASE_DIR),
    }
