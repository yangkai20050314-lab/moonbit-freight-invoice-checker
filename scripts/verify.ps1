param(
    [string]$MoonHome = $env:MOON_HOME
)

$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

if ($MoonHome) {
    $env:MOON_HOME = $MoonHome
    $env:PATH = "$MoonHome\bin;$env:PATH"
}

$repoRoot = Split-Path -Parent $PSScriptRoot
Push-Location $repoRoot
try {
    Write-Host "=== MoonBit Toolchain Version ==="
    & moon version --all

    Write-Host "`n=== 1. moon check (wasm-gc & js) ==="
    & moon check --target wasm-gc
    & moon check --target js

    Write-Host "`n=== 2. moon test (wasm-gc) ==="
    & moon test --target wasm-gc

    Write-Host "`n=== 3. moon test (js) ==="
    & moon test --target js

    Write-Host "`n=== 4. moon run src/cmd/main (offline 7-scenario CLI demo) ==="
    & moon run src/cmd/main
} finally {
    Pop-Location
}
