"""Build the x64 MuMuDesk MSI without modifying the upstream WiX project."""
import json
import os
from pathlib import Path, PureWindowsPath
import subprocess
import sys
import tempfile
import xml.etree.ElementTree as ET

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT))
from scripts.mumudesk_version import windows_versions

UPGRADE_CODE = "{4F4E3C75-2A65-4E9D-9CB7-4CE5D5C03F33}"
EXE = "MuMuDesk.exe"


def _read_windows_metadata(path, script):
    # An environment variable keeps arbitrary paths out of the PowerShell source.
    result = subprocess.check_output(
        ["powershell.exe", "-NoProfile", "-NonInteractive", "-Command",
         "$ErrorActionPreference = 'Stop'\n[Console]::OutputEncoding = [Text.Encoding]::UTF8\n" + script],
        env={**os.environ, "MUMUDESK_INSPECT_PATH": str(Path(path).resolve(strict=True))},
    )
    return json.loads(result.decode("utf-8-sig"))


def verify_executable(path, product_version):
    pe, _ = windows_versions(product_version)
    versions = _read_windows_metadata(path, r"""
$v = (Get-Item -LiteralPath $env:MUMUDESK_INSPECT_PATH).VersionInfo
@{
    File = @($v.FileMajorPart, $v.FileMinorPart, $v.FileBuildPart, $v.FilePrivatePart)
    Product = @($v.ProductMajorPart, $v.ProductMinorPart, $v.ProductBuildPart, $v.ProductPrivatePart)
    FileVersion = $v.FileVersion
    ProductVersion = $v.ProductVersion
    OriginalFilename = $v.OriginalFilename
} | ConvertTo-Json -Compress
""")
    if versions != dict(File=list(pe), Product=list(pe), FileVersion=product_version,
                        ProductVersion=product_version, OriginalFilename=EXE):
        raise ValueError(f"Expected {EXE} {product_version} PE {pe}, found {versions}")


def validate_properties(properties, product_version):
    _, numeric = windows_versions(product_version)
    expected = {
        "ProductName": "MuMuDesk",
        "Manufacturer": "MuMuDesk",
        "ProductVersion": numeric,
        "MUMUDESK_PRODUCT_VERSION": product_version,
        "UpgradeCode": UPGRADE_CODE,
    }
    for key, value in expected.items():
        if properties.get(key) != value:
            raise ValueError(f"MSI {key}: expected {value!r}, found {properties.get(key)!r}")


def verify_msi(path, product_version, file_count=None):
    """Read the finished MSI database without running the installer."""
    metadata = _read_windows_metadata(path, r"""
$db = (New-Object -ComObject WindowsInstaller.Installer).OpenDatabase($env:MUMUDESK_INSPECT_PATH, 0)
$view = $db.OpenView('SELECT `Property`, `Value` FROM `Property`')
$view.Execute()
$properties = @{}
while ($row = $view.Fetch()) { $properties[$row.StringData(1)] = $row.StringData(2) }
$view.Close()
$view = $db.OpenView('SELECT `File`, `FileName`, `Version` FROM `File`')
$view.Execute()
$count = 0
while ($row = $view.Fetch()) {
    if ($row.StringData(1) -eq 'F_MuMuDesk_exe') {
        $name = $row.StringData(2).Split('|')[-1]
        $version = $row.StringData(3)
    }
    $count++
}
$view.Close()
@{ Properties = $properties; FileName = $name; FileVersion = $version; Count = $count } | ConvertTo-Json -Compress
""")
    properties = metadata["Properties"]
    validate_properties(properties, product_version)
    pe, _ = windows_versions(product_version)
    if metadata["FileName"] != EXE or metadata["FileVersion"] != ".".join(map(str, pe)):
        raise ValueError(f"MSI expected {EXE} PE {pe}, found {metadata['FileName']} {metadata['FileVersion']}")
    if file_count is not None and metadata["Count"] != file_count:
        raise ValueError(f"MSI expected {file_count} files, found {metadata['Count']}")
    return properties


def make_wxs(product_version, files):
    _, numeric = windows_versions(product_version)
    root = ET.Element("Wix", {
        "xmlns": "http://wixtoolset.org/schemas/v4/wxs",
        "xmlns:util": "http://wixtoolset.org/schemas/v4/wxs/util",
    })
    package = ET.SubElement(root, "Package", Name="MuMuDesk", Manufacturer="MuMuDesk",
                            Version=numeric, UpgradeCode=UPGRADE_CODE, Scope="perMachine", Language="1033")
    ET.SubElement(package, "Property", Id="MUMUDESK_PRODUCT_VERSION", Value=product_version)
    ET.SubElement(package, "Property", Id="REINSTALLMODE", Value="amus")
    ET.SubElement(package, "Media", Id="1", Cabinet="cab1.cab", EmbedCab="yes")
    # Uninstall the previous release inside the transaction so a failed upgrade can restore it.
    ET.SubElement(package, "MajorUpgrade", Schedule="afterInstallExecute" if os.environ.get("LAB_MODE")=="late" else "afterInstallInitialize",
                  DowngradeErrorMessage="A newer MuMuDesk version is already installed.")
    ET.SubElement(package, "util:CloseApplication", Id="CloseMuMuDesk", Target=EXE,
                  CloseMessage="yes", EndSessionMessage="yes", RebootPrompt="no")
    ET.SubElement(package, "Icon", Id=EXE, SourceFile=r"$(var.SourceDir)\MuMuDesk.exe")
    ET.SubElement(package, "Property", Id="ARPPRODUCTICON", Value=EXE)
    shortcuts = ("DesktopFolder", "ProgramMenuFolder")
    for folder in shortcuts:
        ET.SubElement(package, "StandardDirectory", Id=folder)
    program_files = ET.SubElement(package, "StandardDirectory", Id="ProgramFiles64Folder")
    install = ET.SubElement(program_files, "Directory", Id="INSTALLFOLDER", Name="MuMuDesk")
    feature = ET.SubElement(package, "Feature", Id="MainFeature", Title="MuMuDesk", Level="1")
    for index, relative in enumerate(files):
        path = PureWindowsPath(relative)
        main = str(path) == EXE
        file_id = "MuMuDesk_exe" if main else str(index)
        component_id = f"C_{file_id}"
        guid = "{BEFF0F3F-4655-51D1-A6B1-9C96F7A39052}" if main else "*"
        component = ET.SubElement(install, "Component", Id=component_id, Guid=guid, Bitness="always64")
        if len(path.parts) > 1:
            component.set("Subdirectory", str(path.parent))
        file = ET.SubElement(component, "File", Id=f"F_{file_id}", Name=path.name,
                             Source=f"$(var.SourceDir)\\{path}", KeyPath="yes")
        ET.SubElement(feature, "ComponentRef", Id=component_id)
        if main:
            for folder in shortcuts:
                ET.SubElement(file, "Shortcut", Id=f"MuMuDesk_{folder}", Name="MuMuDesk",
                              Directory=folder, Advertise="yes", WorkingDirectory="INSTALLFOLDER", Icon=EXE)
            ET.SubElement(component, "ServiceInstall", Id="MuMuDeskService", Name="MuMuDesk",
                          DisplayName="MuMuDesk Service", Arguments="--service", Type="ownProcess",
                          Description="MuMuDesk background service", Start="auto", ErrorControl="normal")
            ET.SubElement(component, "ServiceControl", Id="MuMuDeskServiceControl", Name="MuMuDesk",
                          Start="install", Stop="both", Remove="uninstall", Wait="yes")
    ET.SubElement(package, "CustomAction", Id="CloseInstalledTray", Directory="System64Folder",
                  ExeCommand=r'''"[System64Folder]WindowsPowerShell\v1.0\powershell.exe" -NoProfile -NonInteractive -Command "Get-CimInstance Win32_Process | Where-Object { $_.Name -eq 'MuMuDesk.exe' -and $_.ExecutablePath -eq (Join-Path $env:ProgramFiles 'MuMuDesk\MuMuDesk.exe') -and $_.CommandLine -match ' --tray$' } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force }"''', Execute="deferred", Impersonate="no", Return="check")
    ET.SubElement(package, "CustomAction", Id="LaunchMuMuDesk", FileRef="F_MuMuDesk_exe",
                  ExeCommand="", Return="asyncNoWait")
    sequence = ET.SubElement(package, "InstallExecuteSequence")
    ET.SubElement(sequence, "Custom", Action="CloseInstalledTray", After="StopServices", Condition="WIX_UPGRADE_DETECTED OR REMOVE")
    # The transaction runs rollback actions in reverse. Order the service
    # restart immediately after removing the new product, before restoring old files.
    ET.SubElement(package, "CustomAction", Id="RestoreMuMuDeskService", Directory="System64Folder",
                  ExeCommand='"[System64Folder]sc.exe" start MuMuDesk', Execute="rollback",
                  Impersonate="no", Return="ignore")
    ET.SubElement(sequence, "Custom", Action="RestoreMuMuDeskService",
                  After="InstallInitialize" if os.environ.get("LAB_MODE")=="late" else "RemoveExistingProducts", Condition="WIX_UPGRADE_DETECTED AND NOT Installed")
    ET.SubElement(sequence, "Custom", Action="LaunchMuMuDesk", After="InstallFinalize", Condition="NOT REMOVE")
    return ET.ElementTree(root)


def build_msi(args, dist_dir):
    if args.app_name != "MuMuDesk" or args.manufacturer != "MuMuDesk":
        raise ValueError("MuMuDesk MSI requires --app-name MuMuDesk --manufacturer MuMuDesk")
    product_version = (ROOT / "MUMUDESK_VERSION").read_text(encoding="utf-8").strip()
    if args.product_version != product_version or args.version != product_version.split("-")[0]:
        raise ValueError(f"--version and --product-version must match MUMUDESK_VERSION {product_version}")
    if not args.output or args.output.suffix.lower() != ".msi":
        raise ValueError("MuMuDesk MSI requires --output <file.msi>")
    output = args.output.resolve()
    if output.exists():
        raise ValueError("Refusing to replace an existing installer")
    if dist_dir in output.parents:
        raise ValueError("MSI output must be outside the distribution directory")
    files = sorted(path.relative_to(dist_dir) for path in dist_dir.rglob("*") if path.is_file())
    if not any(str(path) == EXE for path in files) or Path("rustdesk.exe") in files:
        raise ValueError(f"Expected {EXE} in {dist_dir} without renaming")
    verify_executable(dist_dir / EXE, product_version)
    output.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=output.parent) as temp:
        wxs = Path(temp, "MuMuDesk.wxs")
        msi = Path(temp, "MuMuDesk.msi")
        make_wxs(product_version, files).write(wxs, encoding="utf-8", xml_declaration=True)
        subprocess.run([args.wix, "build", "-acceptEula", "wix7", "-arch", "x64", "-ext", args.util_extension,
                        "-d", f"SourceDir={dist_dir}", "-pdbtype", "none", "-out", msi, wxs], check=True)
        properties = verify_msi(msi, product_version, len(files))
        msi.rename(output)
    print(f"Verified {output}: {len(files)} files, {properties}")
