param(
    [Parameter(Mandatory = $true)][string]$Installer,
    [Parameter(Mandatory = $true)][string]$Portable
)

$ErrorActionPreference = 'Stop'
$evidence = Join-Path $PWD 'test-evidence'
New-Item -ItemType Directory -Path $evidence -Force | Out-Null
$report = [ordered]@{
    commit = $env:GITHUB_SHA
    runner = $env:ImageOS
    runnerVersion = $env:ImageVersion
    architecture = $env:PROCESSOR_ARCHITECTURE
    portableStarted = $false
    installed = $false
    serviceRunning = $false
    serviceAutomatic = $false
    startMenuShortcut = $false
    startupShortcut = $false
    idInitialized = $false
    outboundBlocked = $false
    onlineRegistration = 'not tested'
    productVersion = ''
    invalidCustomIdRejected = $false
    deploymentVerified = $false
    driverFilesPresent = $false
    clipboardOptionRoundTrip = $false
    installedVersion = ''
}

try {
    $serviceConfig = Join-Path $env:windir 'ServiceProfiles/LocalService/AppData/Roaming/MuMuDesk/config/MuMuDesk.toml'
    $userConfig = Join-Path $env:APPDATA 'MuMuDesk/config/MuMuDesk.toml'
    if ((Test-Path -LiteralPath $serviceConfig) -or (Test-Path -LiteralPath $userConfig)) {
        throw 'Fresh-runner installation check requires no existing MuMuDesk identity'
    }
    $portablePath = (Resolve-Path -LiteralPath $Portable).Path
    $installerPath = (Resolve-Path -LiteralPath $Installer).Path
    # Hosted CI only. Keep these rules in place until the disposable VM is destroyed.
    if ($env:GITHUB_ACTIONS -ne 'true' -or $env:RUNNER_ENVIRONMENT -ne 'github-hosted') {
        throw 'This smoke test requires a fresh GitHub-hosted Windows runner'
    }
    $installedPath = Join-Path $env:ProgramFiles 'MuMuDesk/MuMuDesk.exe'
    $extractedPath = Join-Path $env:LOCALAPPDATA 'mumudesk/MuMuDesk.exe'
    $serverSetting = (Select-String -Path ./src/mumudesk.rs -Pattern '^pub const SERVER: &str = "([^"]+)"').Matches[0].Groups[1].Value
    $serverIP = [System.Net.IPAddress]::Parse($serverSetting.Split(':')[0])
    $group = 'Offline smoke ' + [guid]::NewGuid().ToString('N')
    Set-NetFirewallProfile -Profile Domain,Private,Public -Enabled True
    New-NetFirewallRule -DisplayName "$group relay" -Group $group -Direction Outbound -Profile Any -Action Block -RemoteAddress $serverIP.IPAddressToString | Out-Null
    foreach ($path in @($portablePath, $installerPath, $installedPath, $extractedPath)) {
        New-NetFirewallRule -DisplayName "$group $path" -Group $group -Direction Outbound -Profile Any -Action Block -Program $path | Out-Null
    }
    $rules = @(Get-NetFirewallRule -PolicyStore ActiveStore -Group $group | Where-Object {
        $_.Enabled -eq 'True' -and $_.Direction -eq 'Outbound' -and $_.Action -eq 'Block'
    })
    $profiles = @(Get-NetFirewallProfile -PolicyStore ActiveStore | Where-Object { $_.Enabled -eq 'True' })
    if ($profiles.Count -ne 3 -or $rules.Count -ne 5) { throw 'Outbound isolation unavailable' }
    $report.outboundBlocked = $true

    $portableProcess = Start-Process -FilePath $portablePath -WindowStyle Hidden -PassThru
    $deadline = (Get-Date).AddSeconds(60)
    $expectedPath = [IO.Path]::GetFullPath($extractedPath)
    do {
        Start-Sleep -Seconds 2
        $appProcess = Get-Process -Name MuMuDesk -ErrorAction SilentlyContinue | Where-Object {
            $actualPath = $_.Path
            # The portable launcher can report a relative dot component in the full path.
            $actualPath -and [IO.Path]::GetFullPath($actualPath) -eq $expectedPath
        } | Select-Object -First 1
    } until ($appProcess -or (Get-Date) -gt $deadline)
    if (!$appProcess) { throw 'Portable application did not start at the expected path' }
    $report.portableStarted = $true
    Get-Process -Name MuMuDesk -ErrorAction SilentlyContinue | Stop-Process -Force
    if (!$portableProcess.HasExited) { Stop-Process -Id $portableProcess.Id -Force -ErrorAction SilentlyContinue }

    $installProcess = Start-Process -FilePath $installerPath -ArgumentList '--silent-install' -WindowStyle Hidden -PassThru
    if (!$installProcess.WaitForExit(120000)) { throw 'Silent installer timed out' }
    if ($installProcess.ExitCode -ne 0) { throw "Installer failed: $($installProcess.ExitCode)" }
    $deadline = (Get-Date).AddSeconds(120)
    while (!(Test-Path -LiteralPath $installedPath) -and (Get-Date) -lt $deadline) {
        Start-Sleep -Seconds 2
    }
    if (!(Test-Path -LiteralPath $installedPath)) { throw 'Installed MuMuDesk.exe missing' }
    $report.installed = $true
    $deadline = (Get-Date).AddSeconds(60)
    do {
        Start-Sleep -Seconds 2
        $service = Get-CimInstance Win32_Service -Filter "Name='MuMuDesk'"
    } until (($service -and $service.State -eq 'Running') -or (Get-Date) -gt $deadline)
    if (!$service -or $service.State -ne 'Running') { throw 'MuMuDesk service is not running' }
    $report.serviceRunning = $true
    # The launcher exits before the installer finishes copying the driver directories.
    foreach ($required in @('drivers/RustDeskPrinterDriver/RustDeskPrinterDriver.inf', 'printer_driver_adapter.dll', 'usbmmidd_v2/usbmmidd.inf')) {
        $path = Join-Path (Split-Path -Parent $installedPath) $required
        if (!(Test-Path -LiteralPath $path -PathType Leaf)) { throw "Installed driver component missing: $required" }
    }
    $report.driverFilesPresent = $true
    $report.serviceAutomatic = $service.StartMode -eq 'Auto'
    if (!$report.serviceAutomatic) { throw 'MuMuDesk service does not start automatically' }
    $version = (& $installedPath --version | Out-String).Trim()
    $productVersionSource = (Get-Content -Raw ./MUMUDESK_VERSION).Trim()
    if ($LASTEXITCODE -ne 0 -or !$productVersionSource -or $version -ne $productVersionSource) { throw "Installed product version mismatch: $version" }
    $report.installedVersion = $version
    $protocolVersion = (& $installedPath --protocol-version | Out-String).Trim()
    if ($LASTEXITCODE -ne 0 -or $protocolVersion -ne '1.5.1') { throw "Installed protocol version mismatch: $protocolVersion" }
    $productVersion = (Get-Item -LiteralPath $installedPath).VersionInfo
    $report.productVersion = '{0}.{1}.{2}' -f $productVersion.ProductMajorPart, $productVersion.ProductMinorPart, $productVersion.ProductBuildPart
    if ($report.productVersion -ne $env:VERSION) { throw "Installed product version mismatch: $($report.productVersion)" }
    $expectedOptions = @{
        'custom-rendezvous-server' = '124.220.192.148'
        'relay-server' = '124.220.192.148'
        'api-server' = 'https://desk.521015.xyz'
        'key' = 'EmriYtsTPIL2TTKHtjG+AuClg+U9QaNZ2+whDezyfFA='
    }
    foreach ($optionName in $expectedOptions.Keys) {
        $optionValue = (& $installedPath --option $optionName | Out-String).Trim()
        if ($LASTEXITCODE -ne 0 -or $optionValue -cne $expectedOptions[$optionName]) {
            throw "Installed deployment option mismatch: $optionName"
        }
    }
    $report.deploymentVerified = $true
    $report.startMenuShortcut = Test-Path -LiteralPath "$env:ProgramData/Microsoft/Windows/Start Menu/Programs/MuMuDesk/MuMuDesk.lnk"
    $report.startupShortcut = Test-Path -LiteralPath "$env:ProgramData/Microsoft/Windows/Start Menu/Programs/Startup/MuMuDesk Tray.lnk"
    if (!$report.startMenuShortcut -or !$report.startupShortcut) { throw 'Start menu or startup shortcut missing' }

    Start-Process -FilePath $installedPath -WindowStyle Hidden | Out-Null
    $deadline = (Get-Date).AddSeconds(60)
    do {
        Start-Sleep -Seconds 3
        $deviceId = (& $installedPath --get-id | Out-String).Trim()
    } until (($deviceId -match '^\d{6,16}$|^[a-zA-Z][\w-]{5,15}$') -or (Get-Date) -gt $deadline)
    $report.idInitialized = $deviceId -match '^\d{6,16}$|^[a-zA-Z][\w-]{5,15}$'
    if (!$report.idInitialized) { throw 'Device ID was not initialized' }
    # Exercise the installed client's setting writer and a separate reader.
    # Only turn sharing off on this isolated runner and restore the prior value.
    $previous = (& $installedPath --option enable-clipboard | Out-String).Trim()
    if ($LASTEXITCODE -ne 0 -or $previous -notin @('', 'Y')) { throw 'Unexpected fresh clipboard policy' }
    try {
        & $installedPath --option enable-clipboard N | Out-Null
        if ($LASTEXITCODE -ne 0) { throw 'Clipboard option write failed' }
        $disabled = (& $installedPath --option enable-clipboard | Out-String).Trim()
        if ($LASTEXITCODE -ne 0 -or $disabled -ne 'N') { throw 'Clipboard option was not disabled' }
    } finally {
        & $installedPath --option enable-clipboard $previous | Out-Null
    }
    $restored = (& $installedPath --option enable-clipboard | Out-String).Trim()
    if ($LASTEXITCODE -ne 0 -or $restored -ne $previous) { throw 'Clipboard option was not restored' }
    $report.clipboardOptionRoundTrip = $true
    $invalidIdResult = (& $installedPath --set-id '1bad' | Out-String).Trim()
    $report.invalidCustomIdRejected = $invalidIdResult -eq 'Invalid format'
    if (!$report.invalidCustomIdRejected) { throw 'Invalid custom ID was not rejected' }
    $report | ConvertTo-Json | Set-Content (Join-Path $evidence 'windows-smoke.json')
    $report | ConvertTo-Json
} catch {
    $report['failure'] = $_.Exception.Message
    $report | ConvertTo-Json | Set-Content (Join-Path $evidence 'windows-smoke.json')
    throw
}
