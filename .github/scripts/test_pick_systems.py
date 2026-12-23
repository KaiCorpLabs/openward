import json
import pathlib
import subprocess
import unittest

SCRIPT = pathlib.Path(__file__).with_name("pick-systems.sh")
MAIN, TAG, PR = "refs/heads/main", "refs/tags/v0.4.0-beta.5", "refs/pull/1/merge"


def pick(event, ref, asked="", private="false", docs_only="false"):
    env = {"EVENT": event, "REF": ref, "ASKED": asked, "PRIVATE": private, "DOCS_ONLY": docs_only, "PATH": "/usr/bin:/bin"}
    out = subprocess.run(["bash", SCRIPT], env=env, check=True, capture_output=True, text=True).stdout
    return {s.split("-")[0] for s in json.loads(out.removeprefix("os="))}


class PickSystems(unittest.TestCase):
    def test_public(self):
        every = {"ubuntu", "macos", "windows"}
        for event, ref in (("push", MAIN), ("push", TAG), ("pull_request", PR), ("schedule", MAIN)):
            with self.subTest(event=event, ref=ref):
                self.assertEqual(pick(event, ref), every)

    def test_documents_only_take_no_mac(self):
        self.assertEqual(pick("pull_request", PR, docs_only="true"), {"ubuntu"})

    def test_private(self):
        for event, ref, want in (
            ("push", MAIN, {"ubuntu"}),
            ("pull_request", PR, {"ubuntu"}),
            ("push", TAG, {"ubuntu", "windows"}),
            ("schedule", MAIN, {"ubuntu", "macos", "windows"}),
        ):
            with self.subTest(event=event, ref=ref):
                self.assertEqual(pick(event, ref, private="true"), want)

    def test_by_hand(self):
        for asked, want in (("linux", 1), ("linux-windows", 2), ("all", 3), ("", 3)):
            for private in ("true", "false"):
                with self.subTest(asked=asked, private=private):
                    self.assertEqual(len(pick("workflow_dispatch", TAG, asked, private)), want)


if __name__ == "__main__":
    unittest.main()
