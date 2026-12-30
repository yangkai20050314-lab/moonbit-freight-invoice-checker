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

function Assert-MooncMinVersion {
    Write-Host "`n=== MoonBit Compiler Version Guard (moonc >= 1.0.0-rc3) ==="
    $global:LASTEXITCODE = 0
    $ver = (& moonc -v 2>&1 | Out-String).Trim()
    if ($LASTEXITCODE -ne 0) {
        Write-Error "moonc -v failed with exit code $LASTEXITCODE"
        exit $LASTEXITCODE
    }
    Write-Host "Detected moonc: $ver"
    if ($ver -notmatch 'v?(\d+)\.(\d+)\.(\d+)(?:-([0-9A-Za-z.-]+))?') {
        Write-Error "Unrecognized moonc version: $ver"
        exit 1
    }
    $major = [int]$Matches[1]
    $minor = [int]$Matches[2]
    $patch = [int]$Matches[3]
    $pre = $Matches[4]
    $ok = $false
    if ($major -gt 1 -or ($major -eq 1 -and $minor -gt 0) -or ($major -eq 1 -and $minor -eq 0 -and $patch -gt 0)) {
        $ok = $true
    } elseif ($major -eq 1 -and $minor -eq 0 -and $patch -eq 0) {
        if ([string]::IsNullOrEmpty($pre)) {
            $ok = $true
        } elseif ($pre -match '^rc\.?(\d+)(?:\.\d+)*$' -and [int]$Matches[1] -ge 3) {
            $ok = $true
        }
    }
    if (-not $ok) {
        Write-Error "moonc version '$ver' is below required 1.0.0-rc3"
        exit 1
    }
    Write-Host "Verified moonc >= 1.0.0-rc3."
}

$repoRoot = Split-Path -Parent $PSScriptRoot
Push-Location $repoRoot
try {
    Invoke-Checked -Label 'MoonBit Toolchain Version' -Command { & moon version --all }
    Assert-MooncMinVersion
    Invoke-Checked -Label '1. moon fmt --check' -Command { & moon fmt --check }
    Invoke-Checked -Label '2a. moon check --deny-warn (wasm-gc)' -Command { & moon check --deny-warn --target wasm-gc }
    Invoke-Checked -Label '2b. moon check --deny-warn (js)' -Command { & moon check --deny-warn --target js }
    Invoke-Checked -Label '2c. moon check --deny-warn (wasm)' -Command { & moon check --deny-warn --target wasm }
    Invoke-Checked -Label '2d. moon check --deny-warn (native)' -Command { & moon check --deny-warn --target native }
    Invoke-Checked -Label '3a. moon build (wasm-gc)' -Command { & moon build --target wasm-gc }
    Invoke-Checked -Label '3b. moon build (js)' -Command { & moon build --target js }
    Invoke-Checked -Label '3c. moon build (wasm)' -Command { & moon build --target wasm }
    Invoke-Checked -Label '4a. moon test (wasm-gc)' -Command { & moon test --target wasm-gc }
    Invoke-Checked -Label '4b. moon test (js)' -Command { & moon test --target js }
    Invoke-Checked -Label '4c. moon test (wasm)' -Command { & moon test --target wasm }
    Invoke-Checked -Label '5a. moon run src/cmd/main (wasm-gc)' -Command { & moon run --target wasm-gc src/cmd/main }
    Invoke-Checked -Label '5b. moon run src/cmd/main (js)' -Command { & moon run --target js src/cmd/main }
    Invoke-Checked -Label '6. moon doc' -Command { & moon doc }
    Invoke-Checked -Label '7. moon package --list' -Command { & moon package --list }
} finally {
    Pop-Location
}
exit 0
