param(
    [string]$MoonHome = $env:MOON_HOME
)

$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

if ($MoonHome) {
    $env:MOON_HOME = $MoonHome
    $env:PATH = "$MoonHome\bin;$env:PATH"
}

function Invoke-Checked {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Label,
        [Parameter(Mandatory = $true)]
        [scriptblock]$Command
    )
    Write-Host "`n=== $Label ==="
    $global:LASTEXITCODE = 0
    & $Command
    $code = $LASTEXITCODE
    if ($code -ne 0) {
        Write-Error "$Label failed with exit code $code"
        exit $code
    }
}

$repoRoot = Split-Path -Parent $PSScriptRoot
Push-Location $repoRoot
try {
    Invoke-Checked -Label 'MoonBit Toolchain Version' -Command { & moon version --all }
    Invoke-Checked -Label '1a. moon check (wasm-gc)' -Command { & moon check --target wasm-gc }
    Invoke-Checked -Label '1b. moon check (js)' -Command { & moon check --target js }
    Invoke-Checked -Label '2. moon test (wasm-gc)' -Command { & moon test --target wasm-gc }
    Invoke-Checked -Label '3. moon test (js)' -Command { & moon test --target js }
    Invoke-Checked -Label '4. moon run src/cmd/main (offline 7-scenario CLI demo)' -Command { & moon run src/cmd/main }
} finally {
    Pop-Location
}
exit 0
