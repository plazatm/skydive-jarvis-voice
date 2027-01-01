"""Stop and overlap races. Offline: a fake voice and a sleeping process stand in for
Kokoro and afplay, so nothing is ever audible."""

from __future__ import annotations

import contextlib
import os
import shutil
import signal
import subprocess
import sys
import tempfile
import threading
import time
import unittest
from pathlib import Path
from unittest import mock

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "tts"))

import neural_say  # noqa: E402
from jarvis_voice import backends, config  # noqa: E402

SLEEPER = ["/bin/sleep", "30"]


class FakeKokoro:
    def __init__(self, delay: float = 0.1) -> None:
        self.delay = delay

    def create(self, piece: str, **_: object) -> tuple[str, int]:
        time.sleep(self.delay)
        return piece, 24000


class FakeSoundFile:
    def write(self, path: str, samples: str, rate: int, format: str = "WAV") -> None:
        Path(path).write_text(samples)


def sentences(tag: str, n: int) -> str:
    return " ".join(f"{tag} sentence number {i}, long enough to stand alone." for i in range(n))


def wait_for(condition, timeout: float = 5.0) -> bool:
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        if condition():
            return True
        time.sleep(0.005)
    return False


class RaceCase(unittest.TestCase):
    def setUp(self) -> None:
        self.home = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, self.home, True)
        env = mock.patch.dict(os.environ, {"JARVIS_VOICE_HOME": self.home})
        env.start()
        self.addCleanup(env.stop)
        players = mock.patch.object(backends, "PLAYER_COMMANDS", frozenset({"sleep"}))
        players.start()
        self.addCleanup(players.stop)
        installed = mock.patch.object(backends, "neural_available", return_value=True)
        installed.start()
        self.addCleanup(installed.stop)

    def fake_server(self, delay: float = 0.1):
        """The real chunk writer, one request at a time like the real warm process."""
        lock = threading.Lock()

        def request(req: dict, timeout: float) -> mock.Mock:
            def work() -> None:
                with lock:
                    neural_say.stream(FakeKokoro(delay), FakeSoundFile(), req["text"],
                                      Path(req["stream_dir"]), "v", 1.0, "en-gb", 0.0)
            thread = threading.Thread(target=work, daemon=True)
            thread.start()
            self.addCleanup(thread.join, 5)
            return mock.Mock()
        return request

    def speak(self, text: str) -> None:
        backends.NeuralBackend(config.NeuralSettings()).speak(text)


class StreamIsolationTests(RaceCase):
    def test_stopped_reply_never_leaks_into_the_next(self) -> None:
        heard: list[str] = []

        def play(argv: list[str], *_: object, **__: object) -> int:
            heard.append(Path(argv[-1]).read_text())
            return -signal.SIGTERM if heard[-1].startswith("OLD") else 0

        with mock.patch.object(backends, "_warm_voice_request", side_effect=self.fake_server()), \
                mock.patch.object(backends, "_play", side_effect=play):
            self.speak(sentences("OLD", 4))
            self.speak(sentences("NEW", 3))
        self.assertEqual([h[:3] for h in heard], ["OLD", "NEW", "NEW", "NEW"])

    def test_generator_stops_quietly_when_its_folder_is_gone(self) -> None:
        d = Path(self.home) / "gone"
        d.mkdir()
        thread = threading.Thread(target=lambda: (time.sleep(0.15), shutil.rmtree(d)))
        thread.start()
        neural_say.stream(FakeKokoro(), FakeSoundFile(), sentences("OLD", 6), d, "v", 1.0, "en-gb", 0.0)
        thread.join()
        self.assertFalse(d.exists())

    def test_finished_reply_leaves_no_audio_behind(self) -> None:
        with mock.patch.object(backends, "_warm_voice_request", side_effect=self.fake_server(0.01)), \
                mock.patch.object(backends, "_play", return_value=0):
            self.speak(sentences("NEW", 2))
        self.assertEqual(list(config.state_dir().glob("**/*.wav")), [])

    def test_a_clip_saved_during_the_cleanup_does_not_keep_the_generator_going(self) -> None:
        def rmtree(folder: Path, ignore_errors: bool) -> None:
            for entry in list(folder.iterdir()):
                entry.unlink()
            time.sleep(0.15)     # long enough for the generator to save another clip
            with contextlib.suppress(OSError):
                folder.rmdir()

        with mock.patch.object(backends, "_warm_voice_request", side_effect=self.fake_server(0.05)), \
                mock.patch.object(backends, "_play", return_value=backends.STOPPED), \
                mock.patch.object(backends.shutil, "rmtree", side_effect=rmtree):
            self.speak(sentences("OLD", 8))
        self.assertEqual(list(config.state_dir().glob("stream*")), [])

    def test_only_abandoned_folders_are_cleared(self) -> None:
        for name, age in (("stream", 7200), ("stream-killed", 7200), ("stream-speaking", 0)):
            folder = config.state_dir() / name
            folder.mkdir()
            os.utime(folder, (time.time() - age, time.time() - age))
        backends._remove_abandoned_streams()
        self.assertEqual([d.name for d in config.state_dir().glob("stream*")], ["stream-speaking"])


class StopTests(RaceCase):
    def in_thread(self, target) -> threading.Thread:
        thread = threading.Thread(target=target, daemon=True)
        thread.start()
        return thread

    def test_stop_between_sentences_ends_the_reply(self) -> None:
        heard: list[str] = []

        def play(argv: list[str], *_: object, **__: object) -> int:
            heard.append(argv[-1])
            backends.stop_playback()     # this sentence's player has already exited
            return 0

        with mock.patch.object(backends, "_warm_voice_request", side_effect=self.fake_server(0.01)), \
                mock.patch.object(backends, "_play", side_effect=play):
            self.speak(sentences("OLD", 4))
        self.assertEqual(len(heard), 1)

    def test_stop_before_the_first_sentence_is_ready(self) -> None:
        with mock.patch.object(backends, "_warm_voice_request", side_effect=self.fake_server(0.4)), \
                mock.patch.object(backends, "_play", return_value=0) as play:
            thread = self.in_thread(lambda: self.speak(sentences("OLD", 2)))
            time.sleep(0.1)
            backends.stop_playback()
            thread.join(5)
        play.assert_not_called()

    def test_stop_ends_the_player_that_is_speaking(self) -> None:
        backends._play(SLEEPER, wait=False)
        player = backends._player
        self.addCleanup(player.kill)
        self.assertTrue(backends.stop_playback())
        self.assertEqual(player.wait(2), backends.STOPPED)

    def test_stop_during_synthesis_silences_the_reply(self) -> None:
        neural = backends.NeuralBackend(config.NeuralSettings(), wait=False)
        cloud = backends.ElevenLabsBackend(config.ElevenLabsSettings(), "key", wait=False)
        for backend, audio in ((neural, Path("clip.wav")), (cloud, b"clip")):
            def synthesize(*_: object, audio: object = audio) -> object:
                backends.stop_playback()
                return audio

            with self.subTest(backend.name), \
                    mock.patch.object(type(backend), "synthesize", side_effect=synthesize), \
                    mock.patch.object(backends.subprocess, "Popen") as player:
                backend.speak("Test.")
                player.assert_not_called()

    def test_stop_during_failing_synthesis_does_not_start_the_fallback(self) -> None:
        spare = backends.NoneBackend(spoken=[])

        def slow(*_: object) -> Path:
            backends.stop_playback()
            raise backends.SpeechError("failed after stop")

        neural = backends.NeuralBackend(config.NeuralSettings(), wait=False)
        with mock.patch.object(backends.NeuralBackend, "synthesize", side_effect=slow):
            backends.FallbackBackend(neural, spare).speak("Test.")
        self.assertEqual(spare.spoken, [])

    def test_stop_while_the_player_is_starting(self) -> None:
        real, procs = subprocess.Popen, []

        def popen(*args: object, **kwargs: object) -> subprocess.Popen:
            if args[0] == SLEEPER:
                backends.stop_playback()     # lands before the player's pid is recorded
            proc = real(*args, **kwargs)
            if args[0] == SLEEPER:
                procs.append(proc)
            return proc

        with mock.patch.object(backends.subprocess, "Popen", side_effect=popen):
            thread = self.in_thread(lambda: backends._play(SLEEPER, True))
            thread.join(3)
        alive = thread.is_alive()
        for proc in procs:
            proc.kill()
        self.assertFalse(alive, "the player outlived the stop")

    def test_ending_one_reply_does_not_silence_another_process(self) -> None:
        other = subprocess.Popen(SLEEPER)
        self.addCleanup(other.kill)
        (config.state_dir() / "player.pid").write_text(str(other.pid))
        from jarvis_voice import cli
        with mock.patch.object(backends, "choose", return_value=backends.NoneBackend(spoken=[])), \
                mock.patch.object(cli.signal, "signal"), mock.patch("sys.stderr"):
            cli.main(["say", "Test."])
        time.sleep(0.1)
        self.assertIsNone(other.poll())

    def test_sigterm_while_the_player_is_starting_leaves_nothing_playing(self) -> None:
        script = f"""
import os, signal, subprocess, sys
sys.path.insert(0, {str(ROOT / "src")!r})
from jarvis_voice import backends, cli
real = subprocess.Popen
class Popen(real):
    def __init__(self, argv, **kw):
        super().__init__(argv, **kw)
        if argv[0] == "/bin/sleep":
            print(self.pid, flush=True)
            os.kill(os.getpid(), signal.SIGTERM)
subprocess.Popen = Popen
backends.PLAYER_COMMANDS = frozenset({{"sleep"}})
class Backend:
    name = "fake"
    def speak(self, text): backends._play({SLEEPER!r}, True)
backends.choose = lambda *a, **k: Backend()
cli.main(["say", "Test."])
"""
        done = subprocess.run([sys.executable, "-c", script], capture_output=True, text=True, timeout=10)
        pid = int(done.stdout.split()[0])

        def gone() -> bool:
            try:
                os.kill(pid, 0)
            except ProcessLookupError:
                return True
            return False

        ok = wait_for(gone, 1)
        if not ok:
            os.kill(pid, signal.SIGKILL)
        self.assertTrue(ok, "the player outlived the app's stop")
        self.assertEqual(done.returncode, 143, done.stderr)


if __name__ == "__main__":
    unittest.main()
