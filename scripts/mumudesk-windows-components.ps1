# Pinned inputs for the single-file Windows distribution. No driver runs during packaging.
param(
    [Parameter(Mandatory)][string]$Distribution,
    [Parameter(Mandatory)][string]$Downloads
)
$ErrorActionPreference = 'Stop'
$drivers = Join-Path $Distribution 'drivers'
$ssh = Join-Path $Distribution 'OpenSSH'
$notices = Join-Path $Distribution 'licenses'
New-Item -ItemType Directory -Path $drivers,$ssh,$notices,$Downloads -Force | Out-Null

function Get-MuMuComponent([string]$Url, [string]$Hash, [string]$Name) {
    $file = Join-Path $Downloads $Name
    if (!(Test-Path -LiteralPath $file -PathType Leaf)) {
        $downloaded = $false
        for ($attempt = 1; $attempt -le 3; $attempt++) {
            try {
                Invoke-WebRequest -Uri $Url -OutFile $file -UseBasicParsing -ErrorAction Stop
                $downloaded = $true
                break
            } catch {
                if ($attempt -eq 3) { throw }
                Start-Sleep -Seconds 4
            }
        }
        if (!$downloaded) { throw "Download failed for $Name" }
    }
    if ((Get-FileHash -LiteralPath $file -Algorithm SHA256).Hash -ne $Hash) {
        throw "SHA-256 mismatch for $Name"
    }
    return $file
}

$driverFiles = @(
    (Get-MuMuComponent 'https://github.com/nefarius/ViGEmBus/releases/download/v1.22.0/ViGEmBus_1.22.0_x64_x86_arm64.exe' '89220a7865076b342892f98865f3499fb7c4cfd673159e89d352c360fd014c6a' 'ViGEmBus_1.22.0_x64_x86_arm64.exe')
    (Get-MuMuComponent 'https://github.com/dorssel/usbipd-win/releases/download/v5.3.0/usbipd-win_5.3.0_x64.msi' '1c984914aec944de19b64eff232421439629699f8138e3ddc29301175bc6d938' 'usbipd-win_5.3.0_x64.msi')
    (Get-MuMuComponent 'https://github.com/vadimgrn/usbip-win2/releases/download/v.0.9.8.1/USBip-0.9.8.1-x64.exe' '38cad6d4432b52d5bb9409d9ad03b72fdffc4ada4cd3a48fbeca1a2752a8518a' 'USBip-0.9.8.1-x64.exe')
)
foreach ($driver in $driverFiles) {
    $signature = Get-AuthenticodeSignature -LiteralPath $driver
    if ($signature.Status -ne 'Valid') { throw "Invalid driver package signature for $driver" }
    Copy-Item -LiteralPath $driver -Destination $drivers
}
$licenseFiles = @(
    (Get-MuMuComponent 'https://raw.githubusercontent.com/nefarius/ViGEmBus/v1.22.0/LICENSE' '3959f6ca50466675190590dfd024585744b6456ae7d39a3222e6550d62882586' 'vigem-license.txt')
    (Get-MuMuComponent 'https://raw.githubusercontent.com/dorssel/usbipd-win/v5.3.0/LICENSES/GPL-3.0-only.txt' 'fb981668c18a279e285fc4d83fba1e836cc84dd4daa73c9697d3cfd2d8aca6e0' 'usb-server-license.txt')
    (Get-MuMuComponent 'https://raw.githubusercontent.com/vadimgrn/usbip-win2/v.0.9.8.1/LICENSE.txt' '723572b1487231edcc3a2594da30961c693da7a0d7b676ca718fe3391920b8ca' 'usb-client-license.txt')
)
Copy-Item -LiteralPath $licenseFiles -Destination $notices
Copy-Item -LiteralPath (Join-Path $PSScriptRoot '../docs/MuMuDesk-Windows-Components.md') -Destination $notices

$sdl = Get-MuMuComponent 'https://github.com/libsdl-org/SDL/releases/download/release-3.4.22/SDL3-3.4.22-win32-x64.zip' '274a51d063f1e66dc4a529af80e52e5f9de382be3f045b84f0560d76b277f417' 'SDL3-3.4.22-win32-x64.zip'
$sdlDir = Join-Path $Downloads 'sdl-x64'
Expand-Archive -LiteralPath $sdl -DestinationPath $sdlDir -Force
Copy-Item -LiteralPath (Join-Path $sdlDir 'SDL3.dll') -Destination $Distribution
Copy-Item -LiteralPath (Join-Path $sdlDir 'LICENSE.txt') -Destination (Join-Path $notices 'SDL3.txt')

$openSsh = Get-MuMuComponent 'https://github.com/PowerShell/Win32-OpenSSH/releases/download/10.4.0.0p1-Preview/OpenSSH-Win64.zip' 'b67ff8becd203502190ec42ac7787c24c2cd3325ed7700485fe7a1c83d2a7957' 'OpenSSH-Win64.zip'
$sshDir = Join-Path $Downloads 'ssh-x64'
Expand-Archive -LiteralPath $openSsh -DestinationPath $sshDir -Force
foreach ($file in 'ssh.exe','LICENSE.txt','NOTICE.txt') {
    Copy-Item -LiteralPath (Join-Path $sshDir "OpenSSH-Win64/$file") -Destination $ssh
}

# The signed vendor DLL embeds its builder's absolute paths. Build the same
# upstream LibreSSL release with source remapping, never patch a signed PE.
if ((Get-AuthenticodeSignature -LiteralPath "$ssh/ssh.exe").Status -ne 'Valid') {
    throw 'OpenSSH executable signature invalid'
}
$archive = Get-MuMuComponent 'https://cdn.openbsd.org/pub/OpenBSD/LibreSSL/libressl-4.3.3.tar.gz' 'ff97c432457f349e6ba3d416ab903bc7468f1436f0f32efe5fff808de292c7b8' 'libressl-4.3.3.tar.gz'
tar.exe -xzf $archive -C $Downloads
if ($LASTEXITCODE) { throw 'LibreSSL extraction failed' }
$source = (Resolve-Path -LiteralPath (Join-Path $Downloads 'libressl-4.3.3')).Path
$build = Join-Path $Downloads 'crypto-build'
cmake -S $source -B $build -G 'Visual Studio 17 2022' -A x64 -DBUILD_SHARED_LIBS=ON -DLIBRESSL_APPS=OFF -DLIBRESSL_TESTS=OFF '-DCMAKE_POLICY_VERSION_MINIMUM=3.5' "-DCMAKE_C_FLAGS=/experimental:deterministic /pathmap:$source=LibreSSL"
if ($LASTEXITCODE) { throw 'LibreSSL configure failed' }
cmake --build $build --target crypto --config Release --parallel 3
if ($LASTEXITCODE) { throw 'LibreSSL build failed' }
Copy-Item -LiteralPath "$build/crypto/Release/crypto-57.dll" -Destination "$ssh/libcrypto.dll"
Copy-Item -LiteralPath "$source/COPYING" -Destination "$notices/LibreSSL.txt"
$version = & "$ssh/ssh.exe" -V 2>&1 | Out-String
if ($LASTEXITCODE -or $version -notmatch 'OpenSSH_for_Windows_10\.4p1.*LibreSSL 4\.3\.3') { throw "OpenSSH dependency check failed: $version" }
Write-Output $version
& "$ssh/ssh.exe" -Q key | Out-Null
if ($LASTEXITCODE) { throw 'OpenSSH local key capability query failed' }
