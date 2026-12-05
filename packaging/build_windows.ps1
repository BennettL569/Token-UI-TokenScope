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
$work = Join-Path $root "build\windows-$archLabel"
$icon = Join-Path $work 'TokenScope.ico'
$resource = Join-Path $module "tokenscope_windows_$Architecture.syso"
$goExe = (Get-Command $Go).Source

function Invoke-Go {
    & $goExe @args
    if ($LASTEXITCODE) { throw "Go exited with code $LASTEXITCODE" }
}

# ICO directory entries can reference the original PNGs directly.
function Write-AppIcon {
    $sizes = @(16, 32, 128, 256)
    $offset = 6 + 16 * $sizes.Count
    $images = @()
    $stream = [IO.File]::Create($icon)
    $writer = New-Object IO.BinaryWriter $stream
    try {
        $writer.Write([uint16]0)
        $writer.Write([uint16]1)
        $writer.Write([uint16]$sizes.Count)
        foreach ($size in $sizes) {
            $file = Join-Path $root "Assets.xcassets\AppIcon.appiconset\icon_$($size)x$size.png"
            $data = [IO.File]::ReadAllBytes($file)
            $images += ,$data
            $writer.Write([byte]($size % 256))
            $writer.Write([byte]($size % 256))
            $writer.Write([uint16]0)
            $writer.Write([uint16]1)
            $writer.Write([uint16]32)
            $writer.Write([uint32]$data.Length)
            $writer.Write([uint32]$offset)
            $offset += $data.Length
        }
        foreach ($data in $images) { $writer.Write([byte[]]$data) }
    } finally { $writer.Dispose() }
}

New-Item -ItemType Directory -Force -Path $stage,$work | Out-Null
Write-AppIcon
$previousArch = $env:GOARCH
$previousCgo = $env:CGO_ENABLED
Push-Location $module
try {
    # The resource compiler runs on the host even when cross-building for ARM64.
    $env:GOARCH = (& $goExe env GOHOSTARCH).Trim()
    $env:CGO_ENABLED = '0'
    Invoke-Go run github.com/akavel/rsrc@v0.10.2 -arch $Architecture -manifest desktop/TokenScope.manifest -ico $icon -o $resource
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
