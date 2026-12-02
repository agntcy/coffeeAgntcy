# Copyright AGNTCY Contributors (https://github.com/agntcy)
# SPDX-License-Identifier: Apache-2.0
import pytest

from llm_support import load_sommelier_model_or_skip


@pytest.fixture(scope="session")
def sommelier_model():
    return load_sommelier_model_or_skip()
