"""Choice between the fake and the real model for a test run.

Order of the rules:

1. ``LLM_TEST_BACKEND=fake|real`` wins. ``real`` without credentials is an error.
2. CI (``CI`` set to ``true`` or ``1``) means fake, even with credentials.
3. Real model credentials that the applications already use mean real.
4. Otherwise fake.
"""

from __future__ import annotations

from collections.abc import Mapping
from dataclasses import dataclass

PROXY_VARIABLES = ("LITELLM_PROXY_BASE_URL", "LITELLM_PROXY_API_KEY")

# Provider keys the applications read through litellm (see each project's
# .env.example). They only count together with LLM_MODEL.
PROVIDER_KEY_VARIABLES = (
    "ANTHROPIC_API_KEY",
    "AZURE_API_KEY",
    "GEMINI_API_KEY",
    "GOOGLE_API_KEY",
    "GROQ_API_KEY",
    "NVIDIA_NIM_API_KEY",
    "OPENAI_API_KEY",
)


@dataclass(frozen=True)
class BackendChoice:
    mode: str  # "fake" or "real"
    reason: str


def _merged(environ: Mapping[str, str], dotenv: Mapping[str, str]) -> dict[str, str]:
    # The process environment wins over .env, as it does for the applications,
    # even when it sets a name to an empty string.
    return {**dotenv, **environ}


def has_real_credentials(values: Mapping[str, str]) -> bool:
    if all(values.get(name) for name in PROXY_VARIABLES):
        return True
    return bool(values.get("LLM_MODEL")) and any(
        values.get(name) for name in PROVIDER_KEY_VARIABLES
    )


def choose_backend(
    environ: Mapping[str, str], dotenv: Mapping[str, str]
) -> BackendChoice:
    values = _merged(environ, dotenv)
    override = environ.get("LLM_TEST_BACKEND")

    if override:
        if override not in ("fake", "real"):
            raise ValueError(
                f"LLM_TEST_BACKEND must be 'fake' or 'real', got {override!r}"
            )
        if override == "real" and not has_real_credentials(values):
            raise ValueError(
                "LLM_TEST_BACKEND=real but no real model credentials are set "
                "(LITELLM_PROXY_BASE_URL and LITELLM_PROXY_API_KEY, or "
                "LLM_MODEL with a provider key) in the environment or .env"
            )
        return BackendChoice(override, f"LLM_TEST_BACKEND={override}")

    if environ.get("CI", "").lower() in ("true", "1"):
        return BackendChoice("fake", "CI always uses the fake proxy")

    if has_real_credentials(values):
        return BackendChoice("real", "real model credentials are configured")

    return BackendChoice("fake", "no real model credentials are configured")
