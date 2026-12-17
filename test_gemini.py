import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch
import gemini_tool as g


class ModelPreference(unittest.TestCase):
    def test_selection(self):
        with tempfile.TemporaryDirectory() as folder, patch.object(g, "PREFERENCE", Path(folder)/"model"):
            self.assertEqual(g.resolve_model(), "gemini-4-neon-low")
            for model in g.MODELS:
                g.PREFERENCE.write_text(model)
                self.assertEqual(g.resolve_model(), model)
                self.assertEqual(g.resolve_model("selected"), model)
                self.assertEqual(g.resolve_model("gemini-4-carbon-high"), "gemini-4-carbon-high")
            g.PREFERENCE.write_text("unknown")
            self.assertRaises(ValueError, g.resolve_model)

    def test_cli_arguments(self):
        with tempfile.TemporaryDirectory() as folder, patch.object(g,"PREFERENCE", Path(folder)/"model"), patch.object(g.subprocess,"run") as run:
            run.return_value.returncode = 0
            run.return_value.stdout = "OK"
            g.PREFERENCE.write_text("gemini-4-neon-high")
            self.assertEqual(g.ask({"prompt":"Test"}), "OK")
            command = run.call_args.args[0]
            self.assertEqual(command[command.index("--model")+1], "gemini-4-neon-high")

    def test_parallel_status(self):
        import threading
        from types import SimpleNamespace
        barrier = threading.Barrier(3, timeout=3)
        def fake(command, **kwargs):
            barrier.wait()
            output = {"login":"Signed in as user@example.org (Google OAuth).",
                      "models":"gemini-4-neon-low Gemini",
                      "usage":'{"command":{"data":{"groups":[{"name":"Gemini Models","buckets":[{"window":"5h","remaining_fraction":0.73}]}]}}}'}
            return SimpleNamespace(returncode=0, stdout=output[command[1]])
        with patch.object(g.subprocess,"run",side_effect=fake):
            self.assertEqual(g.status(),{"email":"user@example.org","models":["gemini-4-neon-low"],"quota":"5h 73%"})
