# Run after a Windows x64 build of the server.
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$src = Join-Path $root 'tmp\tracy-src'
$revision = 'f2a4f2529e7e71844c9e434b877770a21ecf7587' # v0.15.0
if (!(Test-Path -LiteralPath $src)) {
    git clone --depth 1 --branch v0.15.0 https://github.com/wolfpld/tracy.git $src
    if ($LASTEXITCODE) { throw 'Cannot fetch Tracy' }
}
if ((git -C $src rev-parse HEAD) -ne $revision) { throw "Expected Tracy $revision in $src" }
$lib = Join-Path $root 'build\bin\lua-language-server.lib'
if (!(Test-Path -LiteralPath $lib)) { throw "Missing server import library $lib" }
if (!(Get-Command cl.exe -ErrorAction SilentlyContinue)) {
    $vs = & "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe" -latest -products '*' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
    Import-Module "$vs\Common7\Tools\Microsoft.VisualStudio.DevShell.dll"
    Enter-VsDevShell -VsInstallPath $vs -SkipAutomaticLocation -Arch amd64 -HostArch amd64
}
$build = Join-Path $root 'tmp\luatracy'
New-Item -ItemType Directory -Force -Path $build | Out-Null
Push-Location $build
try {
    $options = @(
        '/nologo', '/LD', '/O2', '/MD', '/EHsc', '/std:c++17', '/utf-8',
        '/DTRACY_DELAYED_INIT', '/DTRACY_MANUAL_LIFETIME',
        '/DTRACY_ENABLE', '/DTRACY_ON_DEMAND', '/DTRACY_ONLY_LOCALHOST', '/DTRACY_NO_BROADCAST',
        '/DTRACY_NO_SYSTEM_TRACING', '/DTRACY_NO_CONTEXT_SWITCH', '/DTRACY_NO_SAMPLING', '/DTRACY_NO_CRASH_HANDLER',
        "/I$root\3rd\bee.lua\3rd\lua55", "/I$src\public",
        "$PSScriptRoot\luatracy.cpp", "$src\public\TracyClient.cpp", $lib,
        'ws2_32.lib', 'dbghelp.lib', 'secur32.lib', '/link', '/OUT:luatracy.dll'
    )
    & cl.exe @options
    if ($LASTEXITCODE) { throw 'Cannot compile luatracy.dll' }
    Copy-Item -LiteralPath 'luatracy.dll' -Destination "$root\bin\luatracy.dll"
} finally {
    Pop-Location
}
