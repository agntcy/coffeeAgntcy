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

    def begin_attempt(self) -> None:
        pass

    def commit_attempt(self) -> None:
        pass

    def discard_attempt(self) -> None:
        pass


class ScopeRecorder(NullRecorder):
    """In a replay: ``begin`` tells the proxy which recording the test replays."""

    def __init__(self, proxy) -> None:
        self._proxy = proxy

    def begin(self, prompt_id: str) -> None:
        self._proxy.set_scope(prompt_id)


class Recorder:
    active = True

    def __init__(self, directory: Path, secrets: list[str]) -> None:
        self._directory = Path(directory)
        self._secrets = secrets
        self._recordings: dict[str, Recording] = {}
        self._current: Recording | None = None
        self._current_id: str | None = None
        self._sample = 0
        # While an attempt is open its traffic is held here, so a failed attempt
        # leaves nothing in the recording. None: record at once.
        self._attempt: list[tuple] | None = None
        self._lock = threading.Lock()

    def begin(self, prompt_id: str) -> None:
        """Attribute the model traffic that follows to this prompt."""
        with self._lock:
            if prompt_id not in self._recordings:
                self._recordings[prompt_id] = Recording(prompt_id, self._secrets)
            self._current = self._recordings[prompt_id]
            self._current_id = prompt_id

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
            recording = self._require_current()
            if self._attempt is not None:
                self._attempt.append(("final", recording, text))
            else:
                recording.add_final(text)

    def sink(self, request: dict, response: dict) -> None:
        with self._lock:
            recording = self._require_current()
            if self._attempt is not None:
                self._attempt.append(("add", recording, request, response, self._sample))
            else:
                recording.add(request, response, self._sample)

    def begin_attempt(self) -> None:
        """Hold the traffic that follows until ``commit_attempt`` or ``discard_attempt``."""
        with self._lock:
            self._attempt = []

    def commit_attempt(self) -> None:
        """Keep the traffic of the attempt: the sample succeeded."""
        with self._lock:
            held, self._attempt = self._attempt or [], None
            for kind, recording, *rest in held:
                if kind == "final":
                    recording.add_final(*rest)
                else:
                    recording.add(*rest)

    def discard_attempt(self) -> None:
        """Drop the traffic of the attempt: the sample failed and is tried again."""
        with self._lock:
            self._attempt = None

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
