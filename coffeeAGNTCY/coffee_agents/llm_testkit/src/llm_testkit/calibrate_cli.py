"""Command line calibration of one prompt.

    python -m llm_testkit.calibrate_cli --recording R.json --expectations E.json

Exit code: 0 stable, 1 flaky (below the bar), 2 unusable input.

The expectations file holds ``required_terms``, ``forbidden_terms``, an
optional ``min_similarity`` and optional ``similarity_references``. A
similarity threshold is only computed when the references are given and the
sentence embedding model is importable (it is in the corto and lungo test
environments, not in the testkit's own).
"""

from __future__ import annotations

import argparse
import sys
from collections.abc import Callable
from pathlib import Path

from llm_testkit.calibrate import DEFAULT_MIN_PASS_RATE, calibrate, load_expectations
from llm_testkit.recording import Recording

EMBEDDING_MODEL = "all-MiniLM-L6-v2"


def _embedding_scorer(references: list[str]) -> Callable[[str], float] | None:
    """Best cosine similarity to any reference, or None when unavailable."""
    try:
        from sentence_transformers import SentenceTransformer, util
    except ImportError:
        return None
    # The local cache first: it needs no network, so a certificate problem
    # (macOS behind a proxy) does not matter once the model was downloaded.
    try:
        model = SentenceTransformer(EMBEDDING_MODEL, local_files_only=True)
    except Exception:
        try:
            model = SentenceTransformer(EMBEDDING_MODEL)
        except Exception:
            return None
    reference_vectors = model.encode(references, convert_to_tensor=True)

    def score(text: str) -> float:
        vector = model.encode(text, convert_to_tensor=True)
        return float(util.cos_sim(vector, reference_vectors).max())

    return score


def main(
    argv: list[str] | None = None,
    similarity_factory: Callable[[list[str]], Callable[[str], float] | None] = _embedding_scorer,
) -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--recording", required=True, type=Path)
    parser.add_argument("--expectations", required=True, type=Path)
    parser.add_argument("--min-pass-rate", type=float, default=DEFAULT_MIN_PASS_RATE)
    args = parser.parse_args(argv)

    recording = Recording.load(args.recording)
    try:
        expectations, references = load_expectations(args.expectations)
    except ValueError as error:
        print(f"error: {error}", file=sys.stderr)
        return 2
    scorer = similarity_factory(references) if references else None

    try:
        result = calibrate(
            recording.finals, expectations, similarity=scorer,
            min_pass_rate=args.min_pass_rate,
        )
    except ValueError as error:
        print(f"error: {error}", file=sys.stderr)
        return 2

    verdict = "stable" if result.stable else "flaky"
    print(
        f"{recording.prompt_id}: {result.passed}/{result.total} samples pass "
        f"({result.pass_rate:.0%}, bar {args.min_pass_rate:.0%}): {verdict}"
    )
    for failure in result.failures:
        print(f"  sample {failure.index}: {failure.reason}")
    if references and scorer is None:
        print("similarity not computed: the embedding model is not available here")
    elif result.similarity_threshold is not None:
        print(f"similarity threshold: {result.similarity_threshold:.2f}")
        print(f"lowest similarity: {result.similarity_min:.2f}")
        print(f"suggested floor: {result.suggested_floor:.2f}")
    return 0 if result.stable else 1


if __name__ == "__main__":
    sys.exit(main())
