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
    deploymentVerified = $false
    installedVersion = ''
}

try {
    $portablePath = (Resolve-Path -LiteralPath $Portable).Path
    $installerPath = (Resolve-Path -LiteralPath $Installer).Path
    $portableProcess = Start-Process -FilePath $portablePath -WindowStyle Hidden -PassThru
    $deadline = (Get-Date).AddSeconds(60)
    do {
        Start-Sleep -Seconds 2
        $appProcess = Get-Process -Name MuMuDesk -ErrorAction SilentlyContinue | Select-Object -First 1
    } until ($appProcess -or (Get-Date) -gt $deadline)
    if (!$appProcess) { throw 'Portable application did not start' }
    $report.portableStarted = $true
    Get-Process -Name MuMuDesk -ErrorAction SilentlyContinue | Stop-Process -Force
    if (!$portableProcess.HasExited) { Stop-Process -Id $portableProcess.Id -Force -ErrorAction SilentlyContinue }

    $installProcess = Start-Process -FilePath $installerPath -ArgumentList '--silent-install' -WindowStyle Hidden -PassThru
    if (!$installProcess.WaitForExit(120000)) { throw 'Silent installer timed out' }
    if ($installProcess.ExitCode -ne 0) { throw "Installer failed: $($installProcess.ExitCode)" }
    $installedPath = Join-Path $env:ProgramFiles 'MuMuDesk/MuMuDesk.exe'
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
    $report.serviceAutomatic = $service.StartMode -eq 'Auto'
    if (!$report.serviceAutomatic) { throw 'MuMuDesk service does not start automatically' }
    $version = (& $installedPath --version | Out-String).Trim()
    if ($LASTEXITCODE -ne 0 -or $version -ne $env:VERSION) { throw "Installed version mismatch: $version" }
    $report.installedVersion = $version
    $expectedOptions = @{
        'custom-rendezvous-server' = '124.220.192.148'
        'relay-server' = '124.220.192.148'
        'api-server' = 'https://desk.521015.xyz'
        'key' = 'EmriYtsTPIL2TTKHtjG+AuClg+U9QaNZ2+whDezyfFA='
    }
    foreach ($optionName in $expectedOptions.Keys) {
        $optionValue = (& $installedPath --option $optionName | Out-String).Trim()
        if ($LASTEXITCODE -ne 0 -or $optionValue -ne $expectedOptions[$optionName]) {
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
    $report | ConvertTo-Json | Set-Content (Join-Path $evidence 'windows-smoke.json')
    $report | ConvertTo-Json
} catch {
    $report['failure'] = $_.Exception.Message
    $report | ConvertTo-Json | Set-Content (Join-Path $evidence 'windows-smoke.json')
    throw
}
