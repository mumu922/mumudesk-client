"""Regression tests for the trusted Web device-directory export command."""

from __future__ import annotations

import sys
import unittest
from pathlib import Path
from unittest.mock import patch

BACKEND_DIR = Path(__file__).resolve().parent.parent
REPO_ROOT = BACKEND_DIR.parent.parent
sys.path.insert(0, str(BACKEND_DIR))
sys.path.insert(0, str(REPO_ROOT / "web" / "tools"))

import build_web_device_directory as exporter  # noqa: E402


class DeviceDirectoryExportTests(unittest.TestCase):
    def test_build_directory_normalizes_and_verifies_every_entry(self):
        source = {
            "revision": "7",
            "devices": [
                {
                    "id": "200",
                    "uuid": "uuid-2",
                    "peer_addr": "203.0.113.2:21118",
                    "signed_id_pk": "signed-2",
                    "relay": False,
                },
                {
                    "id": "100",
                    "uuid": "uuid-1",
                    "peer_addr": "203.0.113.1:21118",
                    "signed_id_pk": "signed-1",
                },
            ],
        }
        with patch.object(exporter, "_verify_signed_id") as verify:
            result = exporter.build_directory(source, "root-key")
        self.assertEqual(result["revision"], 7)
        self.assertEqual([item["id"] for item in result["devices"]], ["100", "200"])
        self.assertEqual(result["devices"][0]["relay"], True)
        self.assertEqual(verify.call_count, 2)

    def test_build_directory_requires_the_deployment_root_key(self):
        with self.assertRaisesRegex(exporter.WebGatewayError, "必须提供 ID 服务器公钥"):
            exporter.build_directory({"revision": 1, "devices": []}, "")

    def test_build_directory_rejects_duplicate_ids(self):
        item = {
            "id": "100",
            "uuid": "uuid",
            "peer_addr": "8.8.8.8:21118",
            "signed_id_pk": "signed",
        }
        with self.assertRaisesRegex(exporter.WebGatewayError, "重复 ID"):
            exporter.build_directory({"revision": 1, "devices": [item, dict(item)]}, "root-key")


if __name__ == "__main__":
    unittest.main()
