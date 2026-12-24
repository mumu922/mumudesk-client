import subprocess
import tempfile
import unittest
import hashlib
import json
from pathlib import Path


class BuildPathScannerTest(unittest.TestCase):
    def _run(self, root: Path):
        script = Path(__file__).with_name("verify-no-build-paths.ps1")
        return subprocess.run(
            ["pwsh", "-NoProfile", "-File", str(script), "-Root", str(root)],
            text=True,
            encoding="utf-8",
            errors="replace",
            capture_output=True,
            check=False,
        )

    def test_detects_embedded_build_path(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            (root / "bad.bin").write_bytes(b"prefix C:/Users/Administrator/build/file.dart suffix")
            result = self._run(root)
            self.assertNotEqual(result.returncode, 0, result.stdout + result.stderr)

    def test_empty_and_unaligned_utf16_fail_closed(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            result = self._run(root)
            self.assertEqual((result.returncode, "SCAN_FILES: 0" in result.stdout), (1, True))
            (root / "odd.bin").write_bytes(b"x" + "D:/a/project".encode("utf-16le"))
            result = self._run(root)
            self.assertEqual(result.returncode, 1)
            self.assertIn("EXIT_CODE: 1", result.stdout)
            self.assertIn("odd.bin", result.stderr)

    def test_allows_clean_payload(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            (root / "clean.bin").write_bytes(b"MuMuDesk release payload")
            result = self._run(root)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            self.assertIn("PASS:", result.stdout)

    def test_allowlist_requires_exact_path_and_hash(self):
        with tempfile.TemporaryDirectory() as tmp:
            base = Path(tmp)
            root = base / "payload"
            root.mkdir()
            target = root / "third-party" / "vendor.dll"
            target.parent.mkdir()
            target.write_bytes(b"vendor C:/Users/vendor/build/source.c")
            test_allowlist = base / "allowlist.json"
            entry = {
                "path": "third-party/vendor.dll",
                "sha256": hashlib.sha256(target.read_bytes()).hexdigest(),
                "reason": "pinned third-party binary",
            }
            test_allowlist.write_text(json.dumps([entry]), encoding="utf-8")
            script = Path(__file__).with_name("verify-no-build-paths.ps1")
            command = ["pwsh", "-NoProfile", "-File", str(script), "-Root", str(root), "-Allowlist", str(test_allowlist)]
            result = subprocess.run(command, text=True, encoding="utf-8", errors="replace", capture_output=True, check=False)
            self.assertEqual(result.returncode, 0, (result.stdout or "") + (result.stderr or ""))
            self.assertIn("reason=pinned third-party binary", result.stdout)

            entry["sha256"] = "0" * 64
            test_allowlist.write_text(json.dumps([entry]), encoding="utf-8")
            result = subprocess.run(command, text=True, encoding="utf-8", errors="replace", capture_output=True, check=False)
            self.assertNotEqual(result.returncode, 0, (result.stdout or "") + (result.stderr or ""))
            self.assertIn("allowlist SHA-256 mismatch", result.stderr)


if __name__ == "__main__":
    unittest.main()
