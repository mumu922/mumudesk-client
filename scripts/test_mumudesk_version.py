import os
from pathlib import Path
import unittest
from unittest.mock import patch

import build
from scripts.mumudesk_version import windows_versions
from scripts.verify_mumudesk_release import verify_release


class WindowsVersionTest(unittest.TestCase):
    def test_release_verifier_rejects_dirty_worktree(self):
        with patch("scripts.verify_mumudesk_release.subprocess.check_output") as check, \
                patch("scripts.verify_mumudesk_release.build.assert_product_version_consistency"):
            def dirty(command, **kwargs):
                self.assertEqual(command, ["git", "-c", "submodule.recurse=false", "status",
                                           "--porcelain", "--untracked-files=all", "--ignore-submodules=none"])
                return " M MUMUDESK_VERSION"
            check.side_effect = dirty
            with self.assertRaisesRegex(ValueError, "clean worktree"):
                from scripts.verify_mumudesk_release import verify_metadata
                verify_metadata(build.get_version(), "deadbeef", Path("."))

    def test_pe_and_msi_order_across_channels_and_patch(self):
        versions = ["1.1.12", "1.1.13-beta1", "1.1.13-beta499", "1.1.13-rc1",
                    "1.1.13-rc22", "1.1.13-rc398", "1.1.13", "1.1.14-beta1"]
        last_pe, last_msi = (1, 1, 12, 0), (1, 1, 13)  # legacy rc2 MSI
        for version in versions:
            pe, msi = windows_versions(version)
            numeric = tuple(map(int, msi.split(".")))
            self.assertGreater(pe, last_pe)
            self.assertGreater(numeric, last_msi)
            last_pe, last_msi = pe, numeric

    def test_invalid_tag_or_unrepresentable_windows_version_is_refused(self):
        for version in ("v1.1.13", "1.01.13", "1.1.13-rc0", "1.1.13-rc01",
                        "1.1.13-Beta1", "1.1.13-beta500", "1.1.13-rc399",
                        "1.1.13-beta.1", "1.1.65", "1.256.0", "dev"):
            with self.subTest(version=version), self.assertRaises(ValueError):
                windows_versions(version)

    def test_stale_runner_numeric_resource_blocks_release(self):
        version = build.get_version()
        build.assert_product_version_consistency(version)
        read = Path.read_text

        def stale(path, **kwargs):
            text = read(path, **kwargs)
            return (text.replace(build.windows_numeric_version(version), "0,0,0,0")
                    if path.name == "Runner.rc" else text)

        with patch.object(Path, "read_text", stale), self.assertRaisesRegex(RuntimeError, "numeric"):
            build.assert_product_version_consistency(version)

    def test_mismatched_version_override_tag_and_unknown_commit_are_refused(self):
        with self.assertRaisesRegex(RuntimeError, "override"):
            build.get_version("0.0.0-beta1")
        with self.assertRaisesRegex(ValueError, "Release tag"):
            verify_release("v0.0.0-beta1", Path("."), Path("."))
        with patch.dict(os.environ, MUMUDESK_BUILD_COMMIT="unknown"):
            with self.assertRaisesRegex(RuntimeError, "commit hash"):
                build.resolve_build_commit()

