import unittest
from unittest.mock import patch

if __package__:
    from . import mumudesk
else:
    import mumudesk


class MuMuDeskMsiTest(unittest.TestCase):
    version = "1.1.13"
    properties = {
        "ProductName": "MuMuDesk",
        "Manufacturer": "MuMuDesk",
        "ProductVersion": "1.1.13999",
        "MUMUDESK_PRODUCT_VERSION": version,
        "UpgradeCode": "{4F4E3C75-2A65-4E9D-9CB7-4CE5D5C03F33}",
    }

    def test_rejects_wrong_or_missing_installer_properties(self):
        mumudesk.validate_properties(self.properties, self.version)
        for name in self.properties:
            with self.subTest(name=name):
                properties = self.properties.copy()
                del properties[name]
                with self.assertRaisesRegex(ValueError, name):
                    mumudesk.validate_properties(properties, self.version)
                properties[name] = "wrong"
                with self.assertRaisesRegex(ValueError, name):
                    mumudesk.validate_properties(properties, self.version)

    def test_verifies_built_database_before_accepting_output(self):
        database = dict(Properties=self.properties, FileName="MuMuDesk.exe",
                        FileVersion="1.1.13.999", Count=123)
        with patch.object(mumudesk, "_read_windows_metadata", return_value=database):
            self.assertEqual(mumudesk.verify_msi("app.msi", self.version, 123), self.properties)
            for key, invalid in (("FileVersion", "1.1.13.0"), ("Count", 121),
                                 ("FileName", "rustdesk.exe"),
                                 ("Properties", dict(self.properties, ProductVersion="1.1.13"))):
                with self.subTest(key=key), patch.dict(database, {key: invalid}):
                    with self.assertRaises(ValueError):
                        mumudesk.verify_msi("app.msi", self.version, 123)

    def test_wix_uses_the_distribution_and_transactional_upgrade(self):
        files = ["MuMuDesk.exe", "printer_driver_adapter.dll", "drivers/subfolder/driver.inf"]
        package = mumudesk.make_wxs(self.version, files).find("Package")
        self.assertEqual(package.get("UpgradeCode"), self.properties["UpgradeCode"])
        self.assertEqual(package.get("Version"), self.properties["ProductVersion"])
        self.assertEqual(package.find("MajorUpgrade").get("Schedule"), "afterInstallExecute")
        self.assertEqual([f.get("Name") for f in package.iter("File")],
                         ["MuMuDesk.exe", "printer_driver_adapter.dll", "driver.inf"])
        self.assertEqual(package.find(".//ServiceInstall").get("Arguments"), "--service")
        self.assertEqual(package.find(".//ServiceControl").get("Wait"), "no")
        self.assertEqual({s.get("Directory") for s in package.iter("Shortcut")},
                         {"DesktopFolder", "ProgramMenuFolder"})

    def test_upgrade_uses_only_native_service_rollback(self):
        package = mumudesk.make_wxs(self.version, ["MuMuDesk.exe"]).find("Package")
        actions = {action.get("Action") for action in package.find("InstallExecuteSequence")}
        self.assertEqual(actions, {"LaunchMuMuDesk"})
        self.assertIsNone(package.find("CustomAction[@Id='RestoreMuMuDeskService']"))
        self.assertIsNone(package.find("CustomAction[@Id='CloseInstalledTray']"))

    def test_non_versioned_payloads_keep_upgrade_components_and_checksums(self):
        files = ["MuMuDesk.exe", "OpenSSH/libcrypto.dll", "desktop_multi_window_plugin.dll"]
        package = mumudesk.make_wxs(self.version, files).find("Package")
        components = {
            component.find("File").get("Name"): component
            for component in package.iter("Component")
            if component.find("File") is not None
        }
        for relative in ("OpenSSH/libcrypto.dll", "desktop_multi_window_plugin.dll"):
            name = relative.rsplit("/", 1)[-1]
            self.assertEqual(components[name].get("Guid"),
                             mumudesk.component_guid(self.version, relative))
            self.assertEqual(components[name].find("File").get("Checksum"), "yes")
            if name == "libcrypto.dll":
                self.assertEqual(components[name].find("File").get("DefaultVersion"), "4.3.4.0")
            cleanup = package.find(
                f".//Component[@Id='C_Remove_{name.replace('.', '_')}']"
            )
            self.assertEqual(cleanup.find("RemoveFile").get("On"), "install")
        self.assertEqual(
            components["libcrypto.dll"].get("Guid"),
            "{0FCE3981-C90C-5590-B501-EBC9F97C0095}",
        )
        self.assertEqual(
            components["desktop_multi_window_plugin.dll"].get("Guid"),
            "{7F7B8198-DFC3-59DE-ADB7-001CE65F87B0}",
        )

    def test_upgrade_close_and_launch_are_safe_for_silent_transactions(self):
        package = mumudesk.make_wxs(self.version, ["MuMuDesk.exe"]).find("Package")
        close = package.find("util:CloseApplication")
        self.assertEqual(close.get("ElevatedCloseMessage"), "yes")
        self.assertEqual(close.get("ElevatedEndSessionMessage"), "yes")
        self.assertEqual(close.get("TerminateProcess"), "1")
        self.assertEqual(close.get("RebootPrompt"), "no")
        self.assertEqual(close.get("Timeout"), "5")
        launch = package.find("InstallExecuteSequence/Custom")
        self.assertEqual(launch.get("Condition"),
                         "NOT REMOVE AND NOT WIX_UPGRADE_DETECTED AND NOT UPGRADINGPRODUCTCODE AND UILevel >= 3")


if __name__ == "__main__":
    unittest.main()

