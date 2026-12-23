[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][string]$Root,
    [string[]]$File = @(),
    [string[]]$AllowFile = @()
)

$ErrorActionPreference = 'Stop'
$resolved = (Resolve-Path -LiteralPath $Root).Path
$tokens = @(
    'C:\Users\', 'C:/Users/', 'D:\a\', 'D:/a/', 'C:\agent\', 'C:/agent/',
    'C:\vcpkg\', 'C:/vcpkg/', '/home/runner/', '/workspace/',
    'file:///C:/Users/', 'file:///D:/a/'
)

$hits = [System.Collections.Generic.List[object]]::new()
$allowed = @{}
foreach ($name in $AllowFile) { $allowed[$name.Replace('\','/').ToLowerInvariant()] = $true }
$files = @(Get-ChildItem -LiteralPath $resolved -File -Recurse)
foreach ($name in $File) {
    if ([string]::IsNullOrWhiteSpace($name)) { continue }
    $item = Get-Item -LiteralPath $name
    if (!$item.PSIsContainer) { $files += $item }
}
foreach ($file in $files) {
    if ($null -eq $file -or [string]::IsNullOrWhiteSpace([string]$file.FullName)) { continue }
    $bytes = [IO.File]::ReadAllBytes($file.FullName)
    $ascii = [Text.Encoding]::ASCII.GetString($bytes)
    $utf16 = [Text.Encoding]::Unicode.GetString($bytes)
    $relative = if ($file.FullName.StartsWith($resolved, [StringComparison]::OrdinalIgnoreCase)) {
        $file.FullName.Substring($resolved.Length).TrimStart('\','/').Replace('\','/')
    } else { $file.Name }
    $relativeKey = $relative.ToLowerInvariant()
    foreach ($token in $tokens) {
        if ($ascii.IndexOf($token, [StringComparison]::OrdinalIgnoreCase) -ge 0 -or
            $utf16.IndexOf($token, [StringComparison]::OrdinalIgnoreCase) -ge 0) {
            if ($allowed.ContainsKey($relativeKey) -or $allowed.ContainsKey($file.Name.ToLowerInvariant())) {
                $hash = (Get-FileHash -LiteralPath $file.FullName -Algorithm SHA256).Hash.ToLowerInvariant()
                Write-Output "ALLOW: $relative contains $token (explicit third-party component allowlist; sha256=$hash)"
            } else {
                $hits.Add([pscustomobject]@{ File = $file.FullName; Pattern = $token })
            }
        }
    }
}

if ($hits.Count -gt 0) {
    $hits | Format-Table -AutoSize | Out-String | Write-Error
    exit 1
}
Write-Output "PASS: no build-machine path patterns under $resolved"
