#Requires -Version 5.1
[CmdletBinding()]
param([string] $CodexExe)

$ErrorActionPreference = 'Stop'
$market = Join-Path $PSScriptRoot 'PluginMarketplace'
if (-not (Test-Path -LiteralPath (Join-Path $market 'codex-buddy\bin\CodexBuddyPlugin.exe'))) {
    throw 'Extract the complete Codex Buddy Windows ZIP before running this script.'
}

if (-not $CodexExe) {
    $package = Get-AppxPackage OpenAI.Codex | Sort-Object Version -Descending | Select-Object -First 1
    if ($package) {
        $bundled = Join-Path $package.InstallLocation 'app\resources\codex.exe'
        if (Test-Path -LiteralPath $bundled -PathType Leaf) {
            $CodexExe = $bundled
        }
    }
}
if (-not $CodexExe) {
    $cli = Get-Command codex.exe,codex.cmd,codex -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($cli) { $CodexExe = $cli.Source }
}
if (-not $CodexExe) {
    throw 'Install Codex desktop or pass the full path to Codex with -CodexExe.'
}

& $CodexExe plugin marketplace add $market
if ($LASTEXITCODE -ne 0) { throw 'Codex could not add the local marketplace.' }
& $CodexExe plugin add 'codex-buddy@codex-buddy-local'
if ($LASTEXITCODE -ne 0) { throw 'Codex could not install Codex Buddy.' }
Write-Host 'Restart the Codex desktop app, then open Codex Buddy from the sidebar.'
