[CmdletBinding()]
param(
    [string] $DownloadDirectory
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

if (-not $DownloadDirectory) {
    $DownloadDirectory = if (Test-Path -LiteralPath 'C:\CODEX-TEMP' -PathType Container) {
        'C:\CODEX-TEMP'
    } else {
        [System.IO.Path]::GetTempPath()
    }
}

$toolsDirectory = Join-Path $PSScriptRoot '.tools'
$packages = @(
    @{
        Name = 'NASM 3.02'
        Url = 'https://www.nasm.us/pub/nasm/releasebuilds/3.02/win64/nasm-3.02-win64.zip'
        Sha256 = '161d0bfaff53c2f9e9f3e69fd0672323ebabafd1268976a5cec11be92a19aee7'
        Folder = 'nasm'
        Executable = 'nasm-3.02\nasm.exe'
    }
    @{
        Name = 'GoLink 1.0.4.6'
        Url = 'https://godevtool.com/Golink.zip'
        Sha256 = 'f0f682c5fc55217f5b93922475910840f5dcd8467f7891df12d7856554c3d160'
        Folder = 'golink'
        Executable = 'GoLink.exe'
    }
    @{
        Name = 'x64dbg 2026.05.27'
        Url = 'https://github.com/x64dbg/x64dbg/releases/download/2026.05.27/snapshot_2026-05-27_12-11.zip'
        Sha256 = 'd41966dfc5b435a372798245300ca0ab7bb8e48bdbf48512c6fb20fcca427697'
        Folder = 'x64dbg'
        Executable = 'release\x64\x64dbg.exe'
    }
)

foreach ($package in $packages) {
    $destination = Join-Path $toolsDirectory $package.Folder
    $executable = Join-Path $destination $package.Executable
    $marker = Join-Path $destination '.installed'
    if ((Test-Path -LiteralPath $executable -PathType Leaf) -and
        (Test-Path -LiteralPath $marker -PathType Leaf) -and
        ((Get-Content -LiteralPath $marker -Raw).Trim() -eq $package.Sha256)) {
        Write-Host "$($package.Name) is ready."
        continue
    }

    $archive = Join-Path $DownloadDirectory "myfirstgame-$([guid]::NewGuid()).zip"
    try {
        Write-Host "Installing $($package.Name)..."
        Invoke-WebRequest -UseBasicParsing -Uri $package.Url -OutFile $archive -TimeoutSec 90
        if ((Get-FileHash -LiteralPath $archive -Algorithm SHA256).Hash -ne $package.Sha256) {
            throw "SHA-256 mismatch for $($package.Name)."
        }
        Expand-Archive -LiteralPath $archive -DestinationPath $destination -Force
        if (-not (Test-Path -LiteralPath $executable -PathType Leaf)) {
            throw "Missing executable after extracting $($package.Name)."
        }
        Set-Content -LiteralPath $marker -Value $package.Sha256 -Encoding Ascii
        Write-Host "$($package.Name) is ready."
    } finally {
        if (Test-Path -LiteralPath $archive -PathType Leaf) {
            Remove-Item -LiteralPath $archive
        }
    }
}
