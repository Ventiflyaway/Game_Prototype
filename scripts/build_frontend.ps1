$ErrorActionPreference = 'Stop'
$projectRoot = Split-Path -Parent $PSScriptRoot
Push-Location (Join-Path $projectRoot 'frontend')
try {
    if (-not (Test-Path 'node_modules')) {
        npm.cmd ci --legacy-peer-deps
        if ($LASTEXITCODE -ne 0) { throw 'Dependency installation failed' }
    }
    npm.cmd run build
    if ($LASTEXITCODE -ne 0) { throw 'Frontend build failed' }
    $target = Join-Path $projectRoot 'webdemo/reactor-static'
    New-Item -ItemType Directory -Path $target -Force | Out-Null
    Copy-Item -Path 'out/*' -Destination $target -Recurse -Force
    Write-Output "Frontend packaged at $target"
} finally { Pop-Location }
