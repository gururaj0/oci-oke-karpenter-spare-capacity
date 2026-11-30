"""Check that choosing a target writes inputs without applying infrastructure."""
import contextlib
import importlib.util
import io
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
SPEC = importlib.util.spec_from_file_location("configure_spare", ROOT / "scripts/configure_spare.py")
chooser = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(chooser)


class ConfigureSpareTests(unittest.TestCase):
    def invoke(self, path, *args, answers=()):
        with patch("sys.argv", ["configure_spare", "--output", str(path), *args]), patch("builtins.input", side_effect=answers), contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(io.StringIO()):
            chooser.main()

    def test_explicit_ocpus_preserves_activation_setting(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "spare.auto.tfvars.json"
            path.write_text(json.dumps({"enable_spare_buffer": False}))
            self.invoke(path, "--ocpus", "100")
            self.assertEqual(json.loads(path.read_text()), {"enable_spare_buffer": False, "spare_ocpus": 100})

    def test_interactive_ocpus_does_not_enable_or_apply(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "spare.auto.tfvars.json"
            self.invoke(path, answers=["100"])
            self.assertEqual(json.loads(path.read_text()), {"spare_ocpus": 100})

    def test_nonfinite_amount_is_rejected_without_file_creation(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "spare.auto.tfvars.json"
            with self.assertRaises(SystemExit):
                self.invoke(path, "--ocpus", "NaN")
            self.assertFalse(path.exists())

    def test_zero_ocpus_is_rejected(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "spare.auto.tfvars.json"
            with self.assertRaises(SystemExit):
                self.invoke(path, "--ocpus", "0")
            self.assertFalse(path.exists())

    def test_replaces_retired_generated_target_without_changing_activation(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "spare.auto.tfvars.json"
            path.write_text(json.dumps({"spare_capacity": {"amount": 100, "unit": "cores"}, "enable_spare_buffer": False}))
            self.invoke(path, "--ocpus", "100")
            self.assertEqual(json.loads(path.read_text()), {"spare_ocpus": 100, "enable_spare_buffer": False})

    def test_old_unit_flag_is_rejected(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "spare.auto.tfvars.json"
            with self.assertRaises(SystemExit):
                self.invoke(path, "--unit", "cores", "--amount", "100")
            self.assertFalse(path.exists())


if __name__ == "__main__":
    unittest.main()
