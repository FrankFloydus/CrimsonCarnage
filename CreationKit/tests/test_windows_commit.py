"""Exercise the Kit's actual Windows commit script on disposable files."""

import hashlib
import os
from pathlib import Path
import re
import subprocess
import tempfile
import unittest


@unittest.skipUnless(os.name == "nt", "Windows file sharing semantics")
class WindowsCommit(unittest.TestCase):
    def setUp(self):
        source = Path(__file__).parents[1] / "bridge" / "content_bridge.gd"
        script = source.read_text(encoding="utf-8")
        self.commit = re.search('const COMMIT_WINDOWS := """(.*?)"""', script, re.S)[1]
        folder = tempfile.TemporaryDirectory(prefix="kit commit ")
        self.addCleanup(folder.cleanup)
        self.target = Path(folder.name, "world_objects.tscn")
        self.staged = Path(folder.name, "stage.tscn")
        self.target.write_bytes(b"old")
        self.staged.write_bytes(b"new")
        self.env = dict(
            os.environ,
            CREATION_KIT_COMMIT_TARGET=str(self.target),
            CREATION_KIT_COMMIT_SOURCE=str(self.staged),
            CREATION_KIT_COMMIT_REVISION=hashlib.sha256(self.target.read_bytes()).hexdigest(),
            CREATION_KIT_COMMIT_REMOVE="0",
        )

    def run_commit(self, prefix=""):
        return subprocess.run(
            ["powershell.exe", "-NoProfile", "-NonInteractive", "-Command", prefix + self.commit],
            env=self.env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=10,
        )

    def briefly_locked(self, change):
        # Release the read handle at the first backoff, independent of shell startup time.
        return self.run_commit("""
$reader = [IO.File]::OpenRead($env:CREATION_KIT_COMMIT_TARGET)
function Start-Sleep([int]$Milliseconds) {
    $reader.Dispose()
    [Console]::WriteLine('retry')
    """ + change + """
    Microsoft.PowerShell.Utility\\Start-Sleep -Milliseconds $Milliseconds
}
""")

    def test_temporary_reader(self):
        result = self.briefly_locked("")
        self.assertEqual(result.returncode, 0, result.stdout)
        self.assertEqual(result.stdout.strip(), b"retry")
        self.assertEqual(self.target.read_bytes(), b"new")
        self.assertEqual(list(self.target.parent.iterdir()), [self.target])

    def test_revision_changed_during_retry(self):
        result = self.briefly_locked("[IO.File]::WriteAllText($env:CREATION_KIT_COMMIT_TARGET, 'external')")
        self.assertEqual(result.returncode, 2, result.stdout)
        self.assertIn(b"changed on disk", result.stdout)
        self.assertEqual(self.target.read_bytes(), b"external")
        self.assertEqual(self.staged.read_bytes(), b"new")

    def test_persistent_reader(self):
        with self.target.open("rb"):
            result = self.run_commit()
        self.assertEqual(result.returncode, 1, result.stdout)
        self.assertIn(b"File still in use", result.stdout)
        self.assertIn(b"world_objects.tscn", result.stdout)
        self.assertEqual(self.target.read_bytes(), b"old")
        self.assertEqual(self.staged.read_bytes(), b"new")

    def test_create_conflict_does_not_retry(self):
        self.env["CREATION_KIT_COMMIT_REVISION"] = ""
        result = self.run_commit("function Start-Sleep { throw 'unexpected retry' }\n")
        self.assertEqual(result.returncode, 1, result.stdout)
        self.assertNotIn(b"unexpected retry", result.stdout)
        self.assertEqual(self.target.read_bytes(), b"old")


if __name__ == "__main__":
    unittest.main()
