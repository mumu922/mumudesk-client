[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][string]$Root
)

$ErrorActionPreference = 'Stop'
$resolved = (Resolve-Path -LiteralPath $Root).Path
$tokens = @(
    'C:\\Users\\', 'D:\\a\\', 'C:\\agent\\', 'C:\\vcpkg\\',
    '/home/runner/', '/workspace/', 'file:///C:/Users/'
)

$hits = [System.Collections.Generic.List[object]]::new()
foreach ($file in Get-ChildItem -LiteralPath $resolved -File -Recurse) {
    $bytes = [IO.File]::ReadAllBytes($file.FullName)
    $ascii = [Text.Encoding]::ASCII.GetString($bytes)
    $utf16 = [Text.Encoding]::Unicode.GetString($bytes)
    foreach ($token in $tokens) {
        if ($ascii.IndexOf($token, [StringComparison]::OrdinalIgnoreCase) -ge 0 -or
            $utf16.IndexOf($token, [StringComparison]::OrdinalIgnoreCase) -ge 0) {
            $hits.Add([pscustomobject]@{ File = $file.FullName; Pattern = $token })
        }
    }
}

if ($hits.Count -gt 0) {
    $hits | Format-Table -AutoSize | Out-String | Write-Error
    exit 1
}
Write-Output "PASS: no build-machine path patterns under $resolved"
