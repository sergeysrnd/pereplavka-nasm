[CmdletBinding()]
param(
    [switch] $Gui
)

$ErrorActionPreference = 'Stop'

$nasm = Join-Path $PSScriptRoot '.tools\nasm\nasm-3.02\nasm.exe'
$linker = Join-Path $PSScriptRoot '.tools\golink\GoLink.exe'
foreach ($tool in @($nasm, $linker)) {
    if (-not (Test-Path -LiteralPath $tool -PathType Leaf)) {
        throw 'Toolchain is incomplete. Run .\setup.ps1 first.'
    }
}

$sourceDirectory = Join-Path $PSScriptRoot 'src'
$testDirectory = Join-Path $PSScriptRoot 'tests'
$testBuild = Join-Path $PSScriptRoot 'build\tests'
$systemDirectory = [Environment]::SystemDirectory
$kernel32 = Join-Path $systemDirectory 'kernel32.dll'
$windowLibraries = @($kernel32, (Join-Path $systemDirectory 'user32.dll'), (Join-Path $systemDirectory 'gdi32.dll'))
New-Item -ItemType Directory -Force -Path $testBuild | Out-Null

function Compile-TestObject {
    param([string] $Source)

    $objectName = ([IO.Path]::GetFileNameWithoutExtension($Source)) + '.obj'
    $object = Join-Path $testBuild $objectName
    & $nasm -f win64 -Werror -I "$sourceDirectory/" -o $object $Source | Out-Host
    if ($LASTEXITCODE -ne 0) {
        throw "NASM failed for $Source (exit $LASTEXITCODE)."
    }
    $object
}

function Link-TestExecutable {
    param(
        [string] $Name,
        [string] $Entry,
        [string[]] $Objects,
        [string[]] $Libraries,
        [switch] $Windowed
    )

    $executable = Join-Path $testBuild "$Name.exe"
    $linkArguments = @('/dynamicbase', '/nxcompat', '/entry', $Entry, '/debug', 'coff', '/fo', $executable)
    if (-not $Windowed) {
        $linkArguments += '/console'
    }
    $linkArguments += $Objects + $Libraries
    & $linker @linkArguments | Out-Host
    if ($LASTEXITCODE -ne 0) {
        throw "GoLink failed for $Name (exit $LASTEXITCODE)."
    }
    $executable
}

$coreObject = Compile-TestObject (Join-Path $testDirectory 'game-tests.asm')
$coreTest = Link-TestExecutable -Name 'game-tests' -Entry 'testCoreStart' -Objects @($coreObject) -Libraries @($kernel32)
$timingObject = Compile-TestObject (Join-Path $testDirectory 'gui-timing-tests.asm')
$paintObject = Compile-TestObject (Join-Path $sourceDirectory 'gui_paint.asm')
$timingTest = Link-TestExecutable -Name 'gui-timing-tests' -Entry 'testGuiTimingStart' `
    -Objects @($coreObject, $timingObject, $paintObject) -Libraries $windowLibraries

$failures = @()
foreach ($test in @($coreTest, $timingTest)) {
    & $test
    if ($LASTEXITCODE -ne 0) {
        $failures += "$(Split-Path -Leaf $test) (exit $LASTEXITCODE)"
    }
}

if ($Gui) {
    $python = Get-Command python.exe -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if (-not $python) {
        throw 'The window smoke test requires Python 3 on PATH.'
    }
    $gameObject = Compile-TestObject (Join-Path $sourceDirectory 'game.asm')
    $windowObject = Compile-TestObject (Join-Path $sourceDirectory 'gui.asm')
    $windowGame = Link-TestExecutable -Name 'game-gui-smoke' -Entry 'guiStart' -Windowed `
        -Objects @($gameObject, $windowObject, $paintObject) -Libraries $windowLibraries
    & $python.Source (Join-Path $testDirectory 'gui-smoke.py') $windowGame
    if ($LASTEXITCODE -ne 0) {
        $failures += "gui-smoke.py (exit $LASTEXITCODE)"
    }
}

if ($failures.Count -gt 0) {
    throw ('Failed test suites: ' + ($failures -join ', '))
}
Write-Host 'All requested test suites passed.'
