"""Session recorder: collects the model traffic of a prompt test run.

``--llm-record N`` runs a prompt test N times through the recording proxy.
Each prompt gets one recording, replaced as a whole on every recording run
(never merged with an older one).
"""

from __future__ import annotations

import threading
from pathlib import Path

from llm_testkit.recording import Recording


class NullRecorder:
    """Stands in when no recording was asked for, so tests need no branches."""

    active = False

    def begin(self, prompt_id: str) -> None:
        pass

    def set_sample(self, index: int) -> None:
        pass

    def add_final(self, text: str) -> None:
        pass


class Recorder:
    active = True

    def __init__(self, directory: Path, secrets: list[str]) -> None:
        self._directory = Path(directory)
        self._secrets = secrets
        self._recordings: dict[str, Recording] = {}
        self._current: Recording | None = None
        self._sample = 0
        self._lock = threading.Lock()

    def begin(self, prompt_id: str) -> None:
        """Attribute the model traffic that follows to this prompt."""
        with self._lock:
            if prompt_id not in self._recordings:
                self._recordings[prompt_id] = Recording(prompt_id, self._secrets)
            self._current = self._recordings[prompt_id]

    def set_sample(self, index: int) -> None:
        """Attribute the model traffic that follows to this sample (0 based).

        The test calls it at the start of every sample, whatever prompt (step
        of a sequence) the traffic belongs to, so a replay can tell which
        responses were given together.
        """
        with self._lock:
            self._sample = index

    def add_final(self, text: str) -> None:
        with self._lock:
            self._require_current().add_final(text)

    def sink(self, request: dict, response: dict) -> None:
        with self._lock:
            self._require_current().add(request, response, self._sample)

    def _require_current(self) -> Recording:
        if self._current is None:
            raise RuntimeError(
                "model traffic arrived before the test called llm_recorder.begin(prompt_id)"
            )
        return self._current

    def save(self) -> list[Path]:
        paths = []
        for prompt_id, recording in self._recordings.items():
            path = self._directory / f"{prompt_id}.json"
            recording.save(path)
            paths.append(path)
        return paths
