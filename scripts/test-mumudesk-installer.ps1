# Offline lifecycle on an empty hosted runner only.
param([Parameter(Mandatory)][string]$ReleaseDir)
$ErrorActionPreference = 'Stop'
if ($env:CI_INSTALLER_CHECK -ne 'true' -or $env:RUNNER_OS -ne 'Windows') {
    throw 'Requires a disposable GitHub-hosted Windows runner'
}
$root = Join-Path $env:ProgramFiles 'MuMuDesk'
$app = Join-Path $root 'MuMuDesk.exe'
$unpacked = Join-Path $env:LOCALAPPDATA 'mumudesk\MuMuDesk.exe'
$config = Join-Path $env:APPDATA 'MuMuDesk\config'
if ((Test-Path $root) -or (Test-Path $config) -or (Test-Path $unpacked) -or (Get-Service MuMuDesk -ErrorAction SilentlyContinue)) { throw 'MuMuDesk already present' }
$version = (Get-Content MUMUDESK_VERSION -Raw).Trim()
$msi = (Resolve-Path "$ReleaseDir/MuMuDesk-$version-windows-x86_64-install.msi").Path
$portable = (Resolve-Path "$ReleaseDir/MuMuDesk-$version-windows-x86_64-portable.exe").Path
$work = (New-Item -ItemType Directory "$env:RUNNER_TEMP/installer-check").FullName
foreach ($path in $app,$unpacked,$portable) {
    if (Test-Path -LiteralPath $path -PathType Leaf) {
        New-NetFirewallRule -DisplayName "Offline MSI $path" -Direction Outbound -Action Block -Profile Any -Program $path | Out-Null
    }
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
    Write-Output "checking=$Expected observed=$((Get-Item $app).VersionInfo.ProductVersion) initial_state=$($service.Status)"
    $service.WaitForStatus('Running', [TimeSpan]::FromSeconds(30))
    $actual = (Get-Item $app).VersionInfo.ProductVersion
    $service.Refresh()
    if ($service.StartType -ne 'Automatic' -or $actual -ne $Expected) { throw "Unexpected installed version or service state: $actual" }
    $running = @(Get-Process MuMuDesk -ErrorAction SilentlyContinue | Where-Object { $_.Path -eq $app -and $_.SessionId -gt 0 })
    Get-CimInstance Win32_Process -Filter "Name='MuMuDesk.exe'" | ForEach-Object {
        $role = if ($_.CommandLine -match ' --([a-z-]+)') { $Matches[1] } else { 'ui' }
        Write-Output "process id=$($_.ProcessId) role=$role session=$($_.SessionId)"
    }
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
Invoke-MuMuMsi clean $msi
Test-MuMuInstall $version
Invoke-MuMuMsi remove-clean $msi '/x'
Test-MuMuRemoved
if ($env:CI_INSTALLER_CHECK_MODE -eq 'rc22-only') {
    $launcher = Start-Process -WindowStyle Hidden -FilePath $portable -PassThru
    $deadline = (Get-Date).AddSeconds(60)
    $unpackedFull = [IO.Path]::GetFullPath($unpacked).TrimEnd([IO.Path]::DirectorySeparatorChar)
    $child = $null
    do {
        Start-Sleep -Seconds 1
        foreach ($candidate in (Get-CimInstance Win32_Process -Filter "Name='MuMuDesk.exe'" -ErrorAction SilentlyContinue)) {
            if (!$candidate.ExecutablePath) { continue }
            $candidateFull = [IO.Path]::GetFullPath($candidate.ExecutablePath).TrimEnd([IO.Path]::DirectorySeparatorChar)
            if ([StringComparer]::OrdinalIgnoreCase.Equals($candidateFull, $unpackedFull)) { $child = $candidate; break }
        }
    } until ($child -or (Get-Date) -ge $deadline)
    if (!$child) { throw 'Portable child process not observed at normalized unpacked path' }
    $portableVersion = (Get-Item -LiteralPath $unpackedFull).VersionInfo.ProductVersion
    Write-Output "portable process observed, path=$unpackedFull product=$portableVersion pid=$($child.ProcessId)"
    if ($portableVersion -ne $version) { throw "Portable version mismatch: $portableVersion" }
    Stop-Process -Id ([int]$child.ProcessId) -Force
    $remaining = @(Get-CimInstance Win32_Process -Filter "Name='MuMuDesk.exe'" -ErrorAction SilentlyContinue | Where-Object {
        $_.ExecutablePath -and [StringComparer]::OrdinalIgnoreCase.Equals([IO.Path]::GetFullPath($_.ExecutablePath).TrimEnd([IO.Path]::DirectorySeparatorChar), $unpackedFull)
    })
    if ($remaining.Count) { throw "Portable process remains after close: $($remaining.ProcessId -join ',')" }
    Write-Output "rc22-only passed: clean MSI install/uninstall and portable launch/version/close; no seed, upgrade or rollback tests run"
    exit 0
}
$rc2 = Get-MuMuSeed '1.1.13-rc2' '0e019ac9f163eb4de55ae20d44294f30a07c2a20b1c07a57a035131c252edb4a'
$rc4 = Get-MuMuSeed '1.1.13-rc4' '07f9107d9987da12ec6180c63412349e8f140c56f264e30608c583c345d4e969'
Invoke-MuMuMsi seed $rc2
New-Item -ItemType Directory -Path "$config/peers" -Force | Out-Null
'alias = "installer-test"' | Set-Content "$config/peers/900001.toml"
'keep' | Set-Content "$config/installer-check.txt"
Invoke-MuMuMsi upgrade-rc4 $rc4
Test-MuMuInstall '1.1.13-rc4'
Test-MuMuPreserved
Invoke-MuMuMsi upgrade-candidate $msi
Test-MuMuInstall $version
Test-MuMuPreserved
Invoke-MuMuMsi remove-upgrade $msi '/x'
Test-MuMuRemoved
$launcher = Start-Process -WindowStyle Hidden -FilePath $portable -PassThru
$deadline = (Get-Date).AddSeconds(60)
do {
    Start-Sleep -Seconds 1
    $child = Get-Process MuMuDesk -ErrorAction SilentlyContinue | Where-Object { $_.Path -eq $unpacked }
} until ($child -or (Get-Date) -ge $deadline)
if (!$child -or (Get-Item $unpacked).VersionInfo.ProductVersion -ne $version) { throw 'Portable launch failed' }
Write-Output "portable process observed, product=$version"
$child | Stop-Process -Force
# Explicit rollback of the unchanged MSI using Windows Installer's transaction API.
Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class MuMuMsiTransaction {
 [DllImport("msi.dll", CharSet=CharSet.Unicode)] public static extern uint MsiBeginTransaction(string name, uint flags, out uint handle, out IntPtr evt);
 [DllImport("msi.dll", CharSet=CharSet.Unicode)] public static extern uint MsiInstallProduct(string path, string args);
 [DllImport("msi.dll")] public static extern uint MsiSetInternalUI(uint level, IntPtr window);
 [DllImport("msi.dll")] public static extern uint MsiEndTransaction(uint state);
 [DllImport("msi.dll")] public static extern uint MsiCloseHandle(uint handle);
 [DllImport("kernel32.dll")] public static extern bool CloseHandle(IntPtr handle);
}
'@
Invoke-MuMuMsi rollback-seed $rc4
Test-MuMuInstall '1.1.13-rc4'
$before = (Get-FileHash $app,"$root/librustdesk.dll","$root/data/app.so").Hash
[uint32]$handle = 0
$evt = [IntPtr]::Zero
[void][MuMuMsiTransaction]::MsiSetInternalUI(2, [IntPtr]::Zero)
$begin = [MuMuMsiTransaction]::MsiBeginTransaction('MuMuDesk test',0,[ref]$handle,[ref]$evt)
if ($begin) { throw "Transaction begin failed $begin" }
try {
    $rc = [MuMuMsiTransaction]::MsiInstallProduct($msi,'REBOOT=ReallySuppress')
    $during = (Get-Item $app).VersionInfo.ProductVersion
    Write-Output "transaction install=$rc observed=$during"
} finally {
    $rollback = [MuMuMsiTransaction]::MsiEndTransaction(0)
    [void][MuMuMsiTransaction]::MsiCloseHandle($handle)
    [void][MuMuMsiTransaction]::CloseHandle($evt)
}
Write-Output "explicit transaction rollback=$rollback"
if ($rc -or $rollback -or $during -ne $version) { throw 'Rollback not proven' }
Test-MuMuInstall '1.1.13-rc4'
$after = (Get-FileHash $app,"$root/librustdesk.dll","$root/data/app.so").Hash
if (Compare-Object $before $after) { throw 'Rollback payload hashes differ' }
Write-Output 'rollback hashes restored for executable, native library and Flutter AOT'
Test-MuMuPreserved
Invoke-MuMuMsi remove-rollback $rc4 '/x'
Test-MuMuRemoved

