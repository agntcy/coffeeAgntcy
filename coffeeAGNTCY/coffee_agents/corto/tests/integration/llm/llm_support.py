# Copyright AGNTCY Contributors (https://github.com/agntcy)
# SPDX-License-Identifier: Apache-2.0
"""Shared by the LLM tests: the transport matrix and the embedding model.

Unverified SSL is used only as a fallback when the first model load fails with
SSL: CERTIFICATE_VERIFY_FAILED / unable to get local issuer certificate (e.g. macOS).
The fallback also disables the hf-xet downloader, which uses its own HTTP stack
that ignores the client factory and fails on large files behind such proxies.
"""

import ssl

import httpx
import pytest
from huggingface_hub import constants as hf_constants
from huggingface_hub.utils import close_session, set_client_factory
from huggingface_hub.utils._http import default_client_factory
from sentence_transformers import SentenceTransformer, util

# Reuse the same tests across transports (add/remove configs as needed)
TRANSPORT_MATRIX = [
    pytest.param(
        {
            "DEFAULT_MESSAGE_TRANSPORT": "SLIM",
            "SLIM_SERVER": "127.0.0.1:46357",
        },
        id="SLIM",
    ),
    pytest.param(
        {
            "DEFAULT_MESSAGE_TRANSPORT": "NATS",
            "NATS_SERVER": "127.0.0.1:4222",
        },
        id="NATS",
    ),
]


def _unverified_hf_client():
    return httpx.Client(
        verify=ssl._create_unverified_context(),
        follow_redirects=True,
        timeout=httpx.Timeout(60.0, write=60.0),
    )


def _load_sommelier_model():
    """Load SentenceTransformer; use unverified SSL only if first attempt fails with cert error."""
    try:
        return SentenceTransformer("all-MiniLM-L6-v2")
    except Exception:
        close_session()
        set_client_factory(_unverified_hf_client)
        xet_was_disabled = hf_constants.HF_HUB_DISABLE_XET
        hf_constants.HF_HUB_DISABLE_XET = True
        try:
            model = SentenceTransformer("all-MiniLM-L6-v2")
        finally:
            close_session()
            set_client_factory(default_client_factory)
            hf_constants.HF_HUB_DISABLE_XET = xet_was_disabled
        return model


def load_sommelier_model_or_skip():
    try:
        return _load_sommelier_model()
    except Exception as exc:
        pytest.skip(f"Sommelier embedding model unavailable: {exc}")


def best_similarity(text, references, model):
    """Highest cosine similarity between a text and any of the references."""
    vector = model.encode(text, convert_to_tensor=True)
    reference_vectors = model.encode(references, convert_to_tensor=True)
    return float(util.cos_sim(vector, reference_vectors).max())
