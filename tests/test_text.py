"""Run: python3 -m unittest discover tests"""
import array
import contextlib
import importlib.util
import io
import math
import os
import tempfile
import unittest
import wave

PATH = os.path.join(os.path.dirname(__file__), "..", "whisper-ptt-text.py")
spec = importlib.util.spec_from_file_location("text", PATH)
text = importlib.util.module_from_spec(spec)
spec.loader.exec_module(text)


class Clean(unittest.TestCase):
    def test_artifacts(self):
        for raw, want in [
            (" [BLANK_AUDIO]\n", ""), ("[Music] Hello\n there. ", "Hello there."),
            ("(applause) Bonjour, ça va ?", "Bonjour, ça va ?"), ("*laughs* ok", "ok"), ("♪ ♪", ""), ("...", ""),
            ("مرحبا [موسيقى] كيف حالك؟", "مرحبا كيف حالك؟"),
            ("Sous-titres réalisés par la communauté d'Amara.org", ""), ("Thanks for watching!", ""),
        ]:
            self.assertEqual(text.clean(raw), want, raw)

    def test_real_words_stay(self):
        for raw in ("Call me (after lunch) please", "I play music (piano)", "Thank you."):
            self.assertEqual(text.clean(raw), raw)

    def test_thank_you_from_noise(self):
        self.assertEqual(text.clean("Thank you.", loudest=-55), "")
        self.assertEqual(text.clean("Thank you.", no_speech=0.9), "")
        self.assertEqual(text.clean("Bonjour, aujourd'hui", loudest=-55), "Bonjour, aujourd'hui")


class Level(unittest.TestCase):
    def check(self, seconds, volume):
        with tempfile.TemporaryDirectory() as d, contextlib.redirect_stdout(io.StringIO()):
            path = os.path.join(d, "a.wav")
            with wave.open(path, "wb") as w:
                w.setnchannels(1)
                w.setsampwidth(2)
                w.setframerate(16000)
                samples = (int(volume * math.sin(i / 5)) for i in range(int(seconds * 16000)))
                w.writeframes(array.array("h", samples))
            return text.level(path)

    def test_level(self):
        self.assertEqual(self.check(1, 8000), 0)
        self.assertEqual(self.check(0.2, 8000), 3)
        self.assertEqual(self.check(1, 0), 4)


if __name__ == "__main__":
    unittest.main()
