param(
    [string]$LuaMake = "$PSScriptRoot/../3rd/luamake/luamake.exe",
    [ValidateRange(1, 128)]
    [int]$Jobs = 6
)

$ErrorActionPreference = 'Stop'
if ($env:OS -ne 'Windows_NT' -or ![Environment]::Is64BitOperatingSystem) {
    Write-Warning 'This build requires Windows x64 and MSVC.'
    exit 1
}

$build = 'build/pgo'
$name = 'luals-' + [Guid]::NewGuid().ToString('N')
$database = "/PGD:$build/bin/$name.pgd"
$originalPath = $env:Path
$originalProfile = $env:VCPROFILE_PATH
Push-Location -LiteralPath "$PSScriptRoot/.."
try {
    $runtime = & $LuaMake shell where.exe pgort140.dll | Select-Object -First 1
    if (!$runtime) {
        Write-Warning 'MSVC profile runtime pgort140.dll was not found.'
        exit 1
    }
    $options = @('build', 'lua-language-server', 'copy_bootstrap', 'copy_vcrt',
                 '-platform', 'win32-x64', '-builddir', $build, '-vcrtdir', "$build/bin",
                 '-j', $Jobs, '-notest')
    & $LuaMake @options -ldflags "/GENPROFILE $database"
    if ($LASTEXITCODE) { exit $LASTEXITCODE }

    $env:Path = (Split-Path -Parent $runtime) + ';' + $originalPath
    $env:VCPROFILE_PATH = (Resolve-Path -LiteralPath "$build/bin").Path
    Copy-Item -LiteralPath 'make/bootstrap.lua' -Destination "$build/bin/main.lua"
    $exe = "$build/bin/lua-language-server.exe"
    & $exe "$PWD/main.lua" --test vm --mem-limit=2
    if ($LASTEXITCODE) { exit $LASTEXITCODE }
    if (!(Get-ChildItem -LiteralPath "$build/bin" -Filter "$name!*.pgc")) {
        Write-Warning 'VM tests produced no profiling data.'
        exit 1
    }

    & $LuaMake @options -ldflags "/USEPROFILE $database"
    if ($LASTEXITCODE) { exit $LASTEXITCODE }
    & $exe "$PWD/main.lua" --test --mem-limit=2
    if ($LASTEXITCODE) { exit $LASTEXITCODE }
    foreach ($dll in Get-ChildItem -LiteralPath "$build/bin" -Filter '*.dll') {
        if (!(Test-Path -LiteralPath "bin/$($dll.Name)")) {
            Copy-Item -LiteralPath $dll.FullName -Destination 'bin'
        }
    }
    Copy-Item -LiteralPath $exe -Destination 'bin/lua-language-server-pgo.exe'
}
finally {
    $env:Path = $originalPath
    $env:VCPROFILE_PATH = $originalProfile
    Pop-Location
}
