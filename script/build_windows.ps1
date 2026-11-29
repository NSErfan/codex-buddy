#Requires -Version 5.1
[CmdletBinding()]
param([string] $OutputDirectory)

$ErrorActionPreference = 'Stop'
if ($env:OS -ne 'Windows_NT') { throw 'Build this plugin on Windows.' }
$root = Split-Path -Parent $PSScriptRoot
if (-not $OutputDirectory) { $OutputDirectory = Join-Path $root 'dist' }
$build = Join-Path $root '.build\windows'
$venv = Join-Path $root '.build\windows-venv'
$python = Join-Path $venv 'Scripts\python.exe'
$source = Join-Path $root 'Sources\CodexBuddyWindows'
$resources = Join-Path $root 'Sources\CodexBuddyPlugin\Resources'
$original = Join-Path $root 'PluginMarketplace'

if (-not (Test-Path -LiteralPath $python -PathType Leaf)) {
    & py -3.13 -m venv $venv
    if ($LASTEXITCODE -ne 0) { throw 'Python 3.13 is needed to build on Windows.' }
}
& $python -m pip install --quiet --disable-pip-version-check -r (Join-Path $PSScriptRoot 'windows-requirements.txt')
if ($LASTEXITCODE -ne 0) { throw 'Could not install Windows build dependencies.' }
$architecture = & $python -c "import platform; print(platform.machine().lower())"
if ($LASTEXITCODE -ne 0 -or $architecture -ne 'amd64') {
    throw 'Build this package with x64 Python 3.13.'
}

New-Item -ItemType Directory -Force -Path $build,$OutputDirectory | Out-Null
$freeze = @(
    '-m', 'PyInstaller', '--noconfirm', '--onedir', '--name', 'CodexBuddyPlugin',
    '--distpath', (Join-Path $build 'binary'), '--workpath', (Join-Path $build 'pyinstaller'),
    '--specpath', $build,
    '--add-data', "$($source)\library.sql:.", '--add-data', "$($source)\tools.json:.",
    '--add-data', "$($resources):Resources", '--collect-binaries', 'onnxruntime',
    (Join-Path $source 'server.py')
)
& $python @freeze
if ($LASTEXITCODE -ne 0) { throw 'Could not build the Windows MCP server.' }

$temporary = Join-Path $build ('p-' + [Guid]::NewGuid().ToString('N').Substring(0,8))
$package = Join-Path $temporary 'Codex-Buddy-Windows-x64'
try {
    $market = Join-Path $package 'PluginMarketplace'
    $plugin = Join-Path $market 'codex-buddy'
    New-Item -ItemType Directory -Force -Path $plugin | Out-Null
    Copy-Item -LiteralPath (Join-Path $original '.agents') -Destination $market -Recurse -Force
    Copy-Item -LiteralPath (Join-Path $original 'codex-buddy\.codex-plugin') -Destination $plugin -Recurse -Force
    Copy-Item -LiteralPath (Join-Path $original 'codex-buddy\assets') -Destination $plugin -Recurse
    Copy-Item -LiteralPath (Join-Path $resources 'icon.svg') -Destination (Join-Path $plugin 'assets\icon.svg') -Force
    Copy-Item -LiteralPath (Join-Path $build 'binary\CodexBuddyPlugin') -Destination (Join-Path $plugin 'bin') -Recurse
    $utf8 = New-Object System.Text.UTF8Encoding($false)
    $config = Get-Content -LiteralPath (Join-Path $original 'codex-buddy\.mcp.json') -Raw
    [IO.File]::WriteAllText((Join-Path $plugin '.mcp.json'), $config.Replace('./bin/CodexBuddyPlugin', './bin/CodexBuddyPlugin.exe'), $utf8)
    $manifestPath = Join-Path $plugin '.codex-plugin\plugin.json'
    $manifest = Get-Content -LiteralPath $manifestPath -Raw | ConvertFrom-Json
    $manifest | Add-Member -NotePropertyName requires_local_executor -NotePropertyValue $true -Force
    [IO.File]::WriteAllText($manifestPath, ($manifest | ConvertTo-Json -Depth 20), $utf8)
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'install_windows.ps1') -Destination (Join-Path $package 'Install-CodexBuddy.ps1')
    Copy-Item -LiteralPath (Join-Path $root 'docs\windows.md') -Destination (Join-Path $package 'README.md')
    Copy-Item -LiteralPath (Join-Path $root 'LICENSE'),(Join-Path $root 'THIRD_PARTY_NOTICES.md') -Destination $package

    $notices = Join-Path $package 'licenses'
    New-Item -ItemType Directory -Path $notices | Out-Null
    $pythonBase = & $python -c "import sys; print(sys.base_prefix)"
    Copy-Item -LiteralPath (Join-Path $pythonBase 'LICENSE.txt') -Destination (Join-Path $notices 'CPython-LICENSE.txt')
    Get-ChildItem -LiteralPath (Join-Path $venv 'Lib\site-packages') -Directory -Filter '*.dist-info' | ForEach-Object {
        $site = $_
        $license = Join-Path $site.FullName 'licenses'
        if (Test-Path -LiteralPath $license) {
            Copy-Item -LiteralPath $license -Destination (Join-Path $notices $site.Name) -Recurse
        } else {
            Get-ChildItem -LiteralPath $site.FullName -File | Where-Object { $_.Name -match '^(LICENSE|NOTICE|COPYING)' } | ForEach-Object {
                $destination = Join-Path $notices $site.Name
                New-Item -ItemType Directory -Force -Path $destination | Out-Null
                Copy-Item -LiteralPath $_.FullName -Destination $destination
            }
        }
    }

    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $zip = Join-Path ((Resolve-Path -LiteralPath $OutputDirectory).Path) 'Codex-Buddy-Windows-x64.zip'
    if (Test-Path -LiteralPath $zip) { Remove-Item -LiteralPath $zip }
    [IO.Compression.ZipFile]::CreateFromDirectory($package, $zip, [IO.Compression.CompressionLevel]::Optimal, $true)
    Write-Output $zip
} finally {
    $resolved = Resolve-Path -LiteralPath $temporary -ErrorAction SilentlyContinue
    $buildPath = (Resolve-Path -LiteralPath $build).Path + [IO.Path]::DirectorySeparatorChar
    if ($resolved -and $resolved.Path.StartsWith($buildPath, [StringComparison]::OrdinalIgnoreCase)) {
        Remove-Item -LiteralPath $resolved.Path -Recurse -Force
    }
}
