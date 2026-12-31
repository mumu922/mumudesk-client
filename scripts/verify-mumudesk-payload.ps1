[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Dist,
    [Parameter(Mandatory)][string]$Msi,
    [Parameter(Mandatory)][string]$Portable,
    [Parameter(Mandatory)][string]$Output
)
$ErrorActionPreference = 'Stop'
$Dist = (Resolve-Path -LiteralPath $Dist).Path
$Msi = (Resolve-Path -LiteralPath $Msi).Path
$Portable = (Resolve-Path -LiteralPath $Portable).Path
$Output = (New-Item -ItemType Directory -Path $Output).FullName
$extract = Join-Path $Output 'msi'
$single = (New-Item -ItemType Directory -Path "$Output/portable").FullName
Copy-Item -LiteralPath $Portable -Destination $single
$admin = Start-Process -FilePath msiexec.exe -WindowStyle Hidden -Wait -PassThru -ArgumentList "/a `"$Msi`" /qn TARGETDIR=`"$extract`" /L*v `"$Output/extract.log`""
Write-Output "msiexec /a exit=$($admin.ExitCode)"
if ($admin.ExitCode) { throw 'MSI administrative extraction failed' }
# The administrative image also contains a new MSI database. Compare and
# scan the installed file tree, including the nested USB/IP installer.
$payload = (Resolve-Path -LiteralPath "$extract/PFiles64/MuMuDesk").Path
function Get-MuMuPayloadHashes([string]$Directory) {
    Get-ChildItem -LiteralPath $Directory -File -Recurse -Force | ForEach-Object {
        $relative = [IO.Path]::GetRelativePath($Directory, $_.FullName).Replace('\','/')
        $hash = (Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash.ToLowerInvariant()
        "$hash  $relative"
    } | Sort-Object
}
$expected = @(Get-MuMuPayloadHashes $Dist)
$actual = @(Get-MuMuPayloadHashes $payload)
if (!$expected.Count -or (Compare-Object $expected $actual -CaseSensitive)) { throw 'MSI tree differs from dist' }
$expected | Set-Content -LiteralPath "$Output/dist.sha256" -Encoding utf8NoBOM
Write-Output "MSI content matches dist, files=$($expected.Count)"
foreach ($directory in $Dist,$payload,$single) {
    Write-Output "Scanning $directory"
    pwsh -NoProfile -File "$PSScriptRoot/verify-no-build-paths.ps1" -Root $directory -Allowlist "$PSScriptRoot/build-path-allowlist.json"
    if ($LASTEXITCODE -ne 0) { throw "Build path check failed for $directory" }
}
python -B "$PSScriptRoot/verify-portable-payload.py" $Portable $Dist
if ($LASTEXITCODE -ne 0) { throw 'Portable content verification failed' }
