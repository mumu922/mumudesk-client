import unittest
from unittest.mock import patch

if __package__:
    from . import mumudesk
else:
    import mumudesk


class MuMuDeskMsiTest(unittest.TestCase):
    version = "1.1.13-rc22"
    properties = {
        "ProductName": "MuMuDesk",
        "Manufacturer": "MuMuDesk",
        "ProductVersion": "1.1.13622",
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
                        FileVersion="1.1.13.622", Count=123)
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
        self.assertIsNone(package.find("CustomAction[@Id='RestoreMuMuDeskService']"))
        self.assertFalse(any(action.get("Action") == "RestoreMuMuDeskService"
                             for action in package.find("InstallExecuteSequence")))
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


if __name__ == "__main__":
    unittest.main()

