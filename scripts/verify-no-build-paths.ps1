[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][string]$Root,
    [string[]]$File = @(),
    [string]$Allowlist = (Join-Path $PSScriptRoot 'build-path-allowlist.json')
)

$ErrorActionPreference = 'Stop'
$resolved = (Resolve-Path -LiteralPath $Root).Path
$tokens = @(
    'C:\Users\', 'C:/Users/', 'D:\a\', 'D:/a/', 'C:\agent\', 'C:/agent/',
    'C:\vcpkg\', 'C:/vcpkg/', '/home/runner/', '/workspace/',
    'file:///C:/Users/', 'file:///D:/a/', 'C:\hostedtoolcache\', 'C:/hostedtoolcache/'
)

$hits = [System.Collections.Generic.List[object]]::new()
$allowed = @{}
if (!(Test-Path -LiteralPath $Allowlist -PathType Leaf)) { throw 'Missing path allowlist' }
$entries = Get-Content -LiteralPath $Allowlist -Raw | ConvertFrom-Json
foreach ($entry in $entries) {
    if ([string]::IsNullOrWhiteSpace($entry.path) -or
        $entry.sha256 -notmatch '^[0-9a-fA-F]{64}$' -or
        [string]::IsNullOrWhiteSpace($entry.reason)) {
        throw "Invalid build-path allowlist entry: $($entry | ConvertTo-Json -Compress)"
    }
    $key = ([string]$entry.path).Replace('\','/').ToLowerInvariant()
    if ($allowed.ContainsKey($key)) { throw "Duplicate build-path allowlist entry: $key" }
    $allowed[$key] = @{ Sha256 = ([string]$entry.sha256).ToLowerInvariant(); Reason = [string]$entry.reason }
}
$files = @(Get-ChildItem -LiteralPath $resolved -File -Force -Recurse)
$scanned = 0
foreach ($name in $File) {
    if ([string]::IsNullOrWhiteSpace($name)) { continue }
    $item = Get-Item -LiteralPath $name
    if (!$item.PSIsContainer) { $files += $item }
}
foreach ($scanFile in $files) {
    if ($null -eq $scanFile -or [string]::IsNullOrWhiteSpace([string]$scanFile.FullName)) { throw "Invalid scan input" }
    $bytes = [IO.File]::ReadAllBytes($scanFile.FullName)
    $ascii = [Text.Encoding]::ASCII.GetString($bytes)
    $utf16 = [Text.Encoding]::Unicode.GetString($bytes)
    $odd = if ($bytes.Length -gt 1) { [Text.Encoding]::Unicode.GetString($bytes, 1, $bytes.Length - 1) } else { '' }
    $scanned++
    $relative = [IO.Path]::GetRelativePath($resolved, $scanFile.FullName).Replace('\','/')
    $relativeKey = $relative.ToLowerInvariant()
    $matched = @()
    foreach ($token in $tokens) {
        if ($ascii.IndexOf($token, [StringComparison]::OrdinalIgnoreCase) -ge 0 -or
            $utf16.IndexOf($token, [StringComparison]::OrdinalIgnoreCase) -ge 0 -or
            $odd.IndexOf($token, [StringComparison]::OrdinalIgnoreCase) -ge 0) {
            $matched += $token
        }
    }
    if (!$matched.Count -and ($ascii -match '[a-z]:[\\/]Users[\\/]' -or
        $utf16 -match '[a-z]:[\\/]Users[\\/]' -or $odd -match '[a-z]:[\\/]Users[\\/]')) {
        $matched += 'Windows user profile'
    }
    if ($matched.Count -gt 0 -or $allowed.ContainsKey($relativeKey)) {
        $hash = (Get-FileHash -LiteralPath $scanFile.FullName -Algorithm SHA256).Hash.ToLowerInvariant()
        if ($allowed.ContainsKey($relativeKey) -and $allowed[$relativeKey].Sha256 -ceq $hash) {
            Write-Output "ALLOW: $relative sha256=$hash reason=$($allowed[$relativeKey].Reason)"
        } else {
            $reason = if ($allowed.ContainsKey($relativeKey)) { 'allowlist SHA-256 mismatch' } else { 'not allowlisted' }
            $expected = if ($allowed.ContainsKey($relativeKey)) { $allowed[$relativeKey].Sha256 } else { '' }
            $hits.Add([pscustomobject]@{ File = $scanFile.FullName; Pattern = ($matched -join ', '); Sha256 = $hash; Expected = $expected; Reason = $reason })
        }
    }
}

Write-Output "SCAN_FILES: $scanned"
if ($scanned -eq 0) {
    Write-Output "EXIT_CODE: 1"
    throw "Refusing to pass an empty scan"
}

if ($hits.Count -gt 0) {
    $hits | Format-List | Out-String | Write-Error -ErrorAction Continue
    Write-Output "EXIT_CODE: 1"
    exit 1
}
Write-Output "PASS: no unapproved build-machine path patterns under $resolved"
Write-Output "EXIT_CODE: 0"
exit 0
