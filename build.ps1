[CmdletBinding()]
param(
    [switch] $Run,
    [switch] $DebugGame,
    [switch] $Gui
)

$ErrorActionPreference = 'Stop'

if ($Run -and $DebugGame) {
    throw 'Choose either -Run or -DebugGame.'
}

$nasm = Join-Path $PSScriptRoot '.tools\nasm\nasm-3.02\nasm.exe'
$linker = Join-Path $PSScriptRoot '.tools\golink\GoLink.exe'
$debugger = Join-Path $PSScriptRoot '.tools\x64dbg\release\x64\x64dbg.exe'
$requiredTools = @($nasm, $linker)
if ($DebugGame) {
    $requiredTools += $debugger
}
foreach ($tool in $requiredTools) {
    if (-not (Test-Path -LiteralPath $tool -PathType Leaf)) {
        throw 'Toolchain is incomplete. Run .\setup.ps1 first.'
    }
}

$buildDirectory = Join-Path $PSScriptRoot 'build'
$sourceDirectory = Join-Path $PSScriptRoot 'src'
$game = Join-Path $buildDirectory 'game.exe'
$modules = @('game')
$subsystem = @('/console')
$entry = 'start'
$systemDirectory = [Environment]::SystemDirectory
$libraries = @(Join-Path $systemDirectory 'kernel32.dll')
if ($Gui) {
    $game = Join-Path $buildDirectory 'game-gui.exe'
    $modules += 'gui', 'gui_paint'
    $subsystem = @()
    $entry = 'guiStart'
    $libraries += (Join-Path $systemDirectory 'user32.dll'), (Join-Path $systemDirectory 'gdi32.dll')
}
New-Item -ItemType Directory -Force -Path $buildDirectory | Out-Null

$objects = @(
    foreach ($module in $modules) {
        $objectName = $module
        if ($Gui -and $module -eq 'game') {
            $objectName = 'game-core'
        }
        $source = Join-Path $sourceDirectory "$module.asm"
        $object = Join-Path $buildDirectory "$objectName.obj"
        $listing = Join-Path $buildDirectory "$objectName.lst"
        & $nasm -f win64 -Werror -I "$sourceDirectory/" -l $listing -o $object $source
        if ($LASTEXITCODE -ne 0) {
            exit $LASTEXITCODE
        }
        $object
    }
)

$linkArguments = $subsystem + @('/dynamicbase', '/nxcompat', '/entry', $entry, '/debug', 'coff', '/fo', $game) + $objects + $libraries
& $linker @linkArguments
if ($LASTEXITCODE -ne 0) {
    exit $LASTEXITCODE
}
Write-Host "Built $game"

if ($Run) {
    if ($Gui -or [Console]::IsInputRedirected -or [Console]::IsOutputRedirected) {
        $process = Start-Process -FilePath $game -WorkingDirectory $buildDirectory -PassThru -Wait
        exit $process.ExitCode
    }
    & $game
    exit $LASTEXITCODE
}
if ($DebugGame) {
    Start-Process -FilePath $debugger -ArgumentList ('"{0}"' -f $game) -WorkingDirectory $buildDirectory
}
