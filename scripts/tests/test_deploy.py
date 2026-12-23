import os
from pathlib import Path
import subprocess
import tempfile
import unittest


SCRIPT = Path(__file__).resolve().parents[1] / "deploy.sh"


class DeployTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)

        commands = {
            "deploy": """#!/usr/bin/env bash
printf '%s\\n' "$@" > "$DEPLOY_ARGS"
read -r answer
echo "deployment prompt received: $answer"
echo 'deployment stderr' >&2
exit "${DEPLOY_EXIT:-0}"
""",
            "nom": """#!/usr/bin/env bash
printf '%s\\n' "$@" > "$NOM_ARGS"
cat
exit "${NOM_EXIT:-0}"
""",
        }
        for name, contents in commands.items():
            path = self.root / name
            path.write_text(contents)
            path.chmod(0o700)

        self.env = {
            **os.environ, "PATH": f"{self.root}:{os.environ['PATH']}",
            "DEPLOY_ARGS": str(self.root / "deploy.args"),
            "NOM_ARGS": str(self.root / "nom.args"),
        }

    def invoke(self, *args):
        return subprocess.run(
            ["bash", str(SCRIPT), *args], env=self.env,
            input="fixture-answer\n", text=True, capture_output=True,
        )

    def test_monitors_build_json_and_preserves_prompt_input(self):
        result = self.invoke("testhost", "--dry-activate")
        self.assertEqual(result.returncode, 0, result.stderr)

        args = self.root.joinpath("deploy.args").read_text().splitlines()
        self.assertEqual(args, [
            ".#testhost", "--no-progress", "--no-demarcate-output", "--dry-activate",
            "--", "--log-format", "internal-json", "-v",
        ])

        self.assertEqual(self.root.joinpath("nom.args").read_text().strip(), "--json")
        self.assertIn("deployment prompt received: fixture-answer", result.stdout)
        self.assertIn("deployment stderr", result.stdout)

    def test_deploy_failure_is_not_hidden_by_monitor_success(self):
        self.env["DEPLOY_EXIT"] = "42"
        self.assertEqual(self.invoke("testhost").returncode, 42)

    def test_monitor_failure_is_reported(self):
        self.env["NOM_EXIT"] = "23"
        self.assertEqual(self.invoke("testhost").returncode, 23)

    def test_invalid_host_is_rejected_before_deployment(self):
        self.assertNotEqual(self.invoke("-bad").returncode, 0)
        self.assertFalse(self.root.joinpath("deploy.args").exists())


if __name__ == "__main__":
    unittest.main()
