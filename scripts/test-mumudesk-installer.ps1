# Offline lifecycle on an empty hosted runner only.
param([Parameter(Mandatory)][string]$ReleaseDir)
$ErrorActionPreference = 'Stop'
if ($env:GITHUB_ACTIONS -ne 'true' -or $env:RUNNER_ENVIRONMENT -ne 'github-hosted' -or $env:RUNNER_OS -ne 'Windows') {
    throw 'Requires a disposable GitHub-hosted Windows runner'
}
$root = Join-Path $env:ProgramFiles 'MuMuDesk'
$app = Join-Path $root 'MuMuDesk.exe'
$unpacked = Join-Path $env:LOCALAPPDATA 'mumudesk\MuMuDesk.exe'
$config = Join-Path $env:APPDATA 'MuMuDesk\config'
if ((Test-Path $root) -or (Test-Path $config) -or (Test-Path $unpacked) -or (Get-Service MuMuDesk -ErrorAction SilentlyContinue)) { throw 'MuMuDesk already present' }
$version = (Get-Content MUMUDESK_VERSION -Raw).Trim()
$msi = (Join-Path $env:RUNNER_TEMP 'lab-only.msi')
$portable = (Resolve-Path "$ReleaseDir/MuMuDesk-$version-windows-x86_64-portable.exe").Path
$work = (New-Item -ItemType Directory "$env:RUNNER_TEMP/installer-check").FullName
foreach ($path in $app,$unpacked,$portable,(Join-Path $root "RuntimeBroker_mumudesk.exe")) {
    New-NetFirewallRule -DisplayName "Offline MSI $path" -Direction Outbound -Action Block -Profile Any -Program $path | Out-Null
}
Set-NetFirewallProfile -Profile Domain,Private,Public -Enabled True
if (@(Get-NetFirewallProfile -PolicyStore ActiveStore | Where-Object Enabled -eq 'True').Count -ne 3) { throw 'Outbound isolation unavailable' }
function Invoke-MuMuMsi($Name, $File, $Action = '/i') {
    $log = "$work/$Name.log"
    $p = Start-Process -WindowStyle Hidden -FilePath msiexec.exe -PassThru -ArgumentList ($Action + ' "' + $File + '" /qn /norestart /L*v "' + $log + '"')
    if (!$p.WaitForExit(150000)) { throw "$Name installer timeout" }
    Write-Output "$Name exit=$($p.ExitCode)"
    if ($p.ExitCode -ne 0) {
        Select-String -LiteralPath $log -Pattern 'Error [0-9]{4}|Return value 3' | Select-Object -First 6 -ExpandProperty Line
        throw "$Name failed"
    }
}
function Test-MuMuInstall($Expected) {
    $service = Get-Service MuMuDesk
    $service.WaitForStatus('Running', [TimeSpan]::FromSeconds(30))
    $actual = (Get-Item $app).VersionInfo.ProductVersion
    $service.Refresh()
    if ($service.StartType -ne 'Automatic' -or $actual -ne $Expected) { throw "Unexpected installed version or service state: $actual" }
    $running = @(Get-Process MuMuDesk -ErrorAction SilentlyContinue | Where-Object { $_.Path -eq $app -and $_.SessionId -gt 0 })
    Write-Output "installed=$actual service=$($service.Status) start=$($service.StartType) user_processes=$($running.Count)"
}
function Test-MuMuRemoved {
    if ((Test-Path $app) -or (Get-Service MuMuDesk -ErrorAction SilentlyContinue)) { throw 'Application or service remains' }
    Write-Output 'uninstall app_absent=true service_absent=true'
}
function Get-MuMuSeed($Tag,$Hash) {
    $name = "MuMuDesk-$Tag-windows-x86_64-install.msi"
    $file = Join-Path $work $name
    Invoke-WebRequest "https://github.com/$env:GITHUB_REPOSITORY/releases/download/v$Tag/$name" -OutFile $file
    if ((Get-FileHash $file).Hash -ne $Hash) { throw "Wrong seed hash $Tag" }
    return $file
}
function Test-MuMuPreserved {
    if ((Get-Content "$config/peers/900001.toml" -Raw).Trim() -ne 'alias = "installer-test"' -or
        (Get-Content "$config/installer-check.txt" -Raw).Trim() -ne 'keep') { throw 'Profile fixture changed' }
    Write-Output 'profile_marker=true peer_file=true'
}
$rc4 = Get-MuMuSeed '1.1.13-rc4' '07f9107d9987da12ec6180c63412349e8f140c56f264e30608c583c345d4e969'
# Explicit rollback of the unchanged MSI using Windows Installer's transaction API.
Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class MuMuMsiTransaction {
 [DllImport("msi.dll", CharSet=CharSet.Unicode)] public static extern uint MsiEnableLog(uint mode, string file, uint options);
 [DllImport("msi.dll", CharSet=CharSet.Unicode)] public static extern uint MsiBeginTransaction(string name, uint flags, out uint handle, out IntPtr evt);
 [DllImport("msi.dll", CharSet=CharSet.Unicode)] public static extern uint MsiInstallProduct(string path, string args);
 [DllImport("msi.dll")] public static extern uint MsiSetInternalUI(uint level, IntPtr window);
 [DllImport("msi.dll")] public static extern uint MsiEndTransaction(uint state);
 [DllImport("msi.dll")] public static extern uint MsiCloseHandle(uint handle);
 [DllImport("kernel32.dll")] public static extern bool CloseHandle(IntPtr handle);
}
'@
function Show-MuMuState($stage) {
    Write-Output "STATE $stage"
    if (Test-Path $app) { Write-Output "exe=$((Get-Item $app).VersionInfo.ProductVersion) hash=$((Get-FileHash $app).Hash) dll=$((Get-FileHash "$root/librustdesk.dll").Hash)" }
    Get-CimInstance Win32_Service -Filter "Name='MuMuDesk'" | Format-List State,ExitCode,StartMode,PathName,ProcessId
    Get-Process MuMuDesk -ErrorAction SilentlyContinue | Select-Object Id,SessionId,Path | Format-Table
}
Invoke-MuMuMsi rollback-seed $rc4
Test-MuMuInstall '1.1.13-rc4'
Show-MuMuState Before
$beginTest=Get-Date
[void][MuMuMsiTransaction]::MsiEnableLog(0x1fff,"$work/transaction.log",2)
[uint32]$handle = 0
$evt = [IntPtr]::Zero
[void][MuMuMsiTransaction]::MsiSetInternalUI(2, [IntPtr]::Zero)
$begin = [MuMuMsiTransaction]::MsiBeginTransaction('MuMuDesk test',0,[ref]$handle,[ref]$evt)
if ($begin) { throw "Transaction begin failed $begin" }
try {
    $rc = [MuMuMsiTransaction]::MsiInstallProduct($msi,'REBOOT=ReallySuppress')
    Show-MuMuState During
    $diff = @(Get-ChildItem $env:RUNNER_TEMP/extracted/PFiles64/MuMuDesk -Recurse -File | Where-Object {
        $name = [IO.Path]::GetRelativePath((Join-Path $env:RUNNER_TEMP 'extracted/PFiles64/MuMuDesk'),$_.FullName)
        $installedPath = Join-Path $root $name
        if (!(Test-Path -LiteralPath $installedPath)) { $true } else { (Get-FileHash $installedPath).Hash -ne (Get-FileHash $_.FullName).Hash }
    })
    Write-Output "ssh hash=$((Get-FileHash $root/OpenSSH/libcrypto.dll -ErrorAction SilentlyContinue).Hash) diff_count=$($diff.Count) diff=$($diff.Name -join ',')"
    $during = (Get-Item $app).VersionInfo.ProductVersion
    Write-Output "transaction install=$rc observed=$during"
} finally {
    $rollback = [MuMuMsiTransaction]::MsiEndTransaction(0)
    [void][MuMuMsiTransaction]::MsiCloseHandle($handle)
    [void][MuMuMsiTransaction]::CloseHandle($evt)
}
Write-Output "explicit transaction rollback=$rollback"
Show-MuMuState After
Start-Sleep -Seconds 5
Show-MuMuState Later
Get-WinEvent -FilterHashtable @{LogName='System';ProviderName='Service Control Manager';StartTime=$beginTest} -ErrorAction SilentlyContinue | Where-Object Message -Match 'MuMuDesk' | Select-Object -First 16 Id,Message | Format-List
Get-Content "$work/transaction.log" | Select-String -Pattern 'RestoreMuMuDeskService|Service(Control|Install|Uninstall)\(|RemoveExistingProducts|Rollback:|Error 19[0-9]{2}|Executing op: FileCopy.*MuMuDesk.exe|reboot required|in use|[.]rbf.*MuMuDesk.exe' | ForEach-Object { $_.Line.Substring(0,[Math]::Min($_.Line.Length,300)) } | Select-Object -Last 40
Test-MuMuInstall '1.1.13-rc4'
