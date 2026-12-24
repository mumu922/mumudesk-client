import tempfile
import unittest
import runpy
from pathlib import Path

sanitize = runpy.run_path(str(Path(__file__).with_name("sanitize-flutter-paths.py")))["sanitize"]


class SanitizeBuildPathsTest(unittest.TestCase):
    def test_removes_checkout_user_registry_and_agent_paths_in_ascii_and_utf16(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            content = (
                b"file:///C:/Users/Administrator/repo/flutter/main.dart\0"
                b"C:\\Users\\Administrator\\.cargo\\registry\\src\\lib.rs\0"
                + "C:\\Users\\Administrator\\AppData\\vcpkg\\port.c".encode("utf-16le")
                + "C:\\agent\\_work\\project\\source.c".encode("utf-16le")
            )
            artifact = root / "app.bin"
            artifact.write_bytes(content)

            self.assertEqual(sanitize(root), 1)
            cleaned = artifact.read_bytes()
            for path in (
                b"C:/Users/",
                b"C:\\Users\\",
                "C:\\Users\\".encode("utf-16le"),
                "C:\\agent\\".encode("utf-16le"),
            ):
                self.assertNotIn(path, cleaned)

    def test_never_consumes_adjacent_non_terminated_rust_constants(self):
        with tempfile.TemporaryDirectory() as temp:
            path = Path(temp) / 'plugin.dll'
            original = b'C:\\Users\\builder\\.cargo\\a.rs' + bytes([0x21, 0x1f, 0xe0, 0]) + b'next'
            path.write_bytes(original)
            self.assertEqual(sanitize(path), 1)
            result = path.read_bytes()
            self.assertEqual(len(result), len(original))
            self.assertNotIn(b'builder', result)
            self.assertTrue(result.endswith(original[original.index(b'.cargo'):]))

    def test_non_ascii_account_and_flutter_sdk_are_removed(self):
        with tempfile.TemporaryDirectory() as temp:
            path = Path(temp) / 'app.so'
            name = 'E:/Users/开发者/'
            raw = name.encode() + b'a\0x' + name.encode('utf-16le') + b'C:/hostedtoolcache/flutter'
            path.write_bytes(raw)
            self.assertEqual(sanitize(path), 1)
            result = path.read_bytes()
            self.assertEqual(len(result), len(raw))
            for token in ['开发者'.encode(), '开发者'.encode('utf-16le'), b'hostedtoolcache']:
                self.assertNotIn(token, result)

    def test_sanitizes_a_single_binary_path(self):
        with tempfile.TemporaryDirectory() as temp:
            artifact = Path(temp) / "dylib_virtual_display.dll"
            artifact.write_bytes(b"C:\\Users\\Administrator\\.cargo\\registry\\src\\lib.rs\0")
            self.assertEqual(sanitize(artifact), 1)
            self.assertNotIn(b"C:\\Users\\", artifact.read_bytes())


if __name__ == "__main__":
    unittest.main()
