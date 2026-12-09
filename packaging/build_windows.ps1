[CmdletBinding()]
param(
    [ValidateSet('amd64','arm64')][string]$Architecture = 'amd64',
    [string]$Go = 'go',
    [string]$Version = ''
)

$ErrorActionPreference = 'Stop'
$root = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$module = Join-Path $root 'tools\windows-exporter'
$baseVersion = (Get-Content -Raw -LiteralPath (Join-Path $root 'VERSION')).Trim()
$version = if ($Version) { $Version } else { $baseVersion }
$archLabel = if ($Architecture -eq 'amd64') { 'x64' } else { 'arm64' }
$stage = Join-Path $root "dist\TokenScope-$version-Windows-$archLabel"
$resource = Join-Path $module "tokenscope_windows_$Architecture.syso"
$goExe = (Get-Command $Go).Source

function Invoke-Go {
    & $goExe @args
    if ($LASTEXITCODE) { throw "Go exited with code $LASTEXITCODE" }
}

New-Item -ItemType Directory -Force -Path $stage | Out-Null
$previousArch = $env:GOARCH
$previousCgo = $env:CGO_ENABLED
Push-Location $module
try {
    # The resource compiler runs on the host even when cross-building for ARM64.
    $env:GOARCH = (& $goExe env GOHOSTARCH).Trim()
    $env:CGO_ENABLED = '0'
    Invoke-Go run github.com/tc-hib/go-winres@v0.3.3 make --in desktop/winres.json --arch $Architecture --out tokenscope --file-version $version --product-version $version
    $env:GOARCH = $Architecture
    $exe = Join-Path $stage 'TokenScope.exe'
    Invoke-Go build -tags 'desktop,production' -trimpath -ldflags "-s -w -H windowsgui -X main.desktopVersion=$version" -o $exe .
    Copy-Item -LiteralPath (Join-Path $root 'LICENSE') -Destination $stage
    $zip = Join-Path $root "dist\TokenScope-$version-Windows-$archLabel.zip"
    Compress-Archive -LiteralPath $exe,(Join-Path $stage 'LICENSE') -DestinationPath $zip -Force
    Write-Output $zip
} finally {
    if (Test-Path -LiteralPath $resource) { Remove-Item -LiteralPath $resource }
    $env:GOARCH = $previousArch
    $env:CGO_ENABLED = $previousCgo
    Pop-Location
}
