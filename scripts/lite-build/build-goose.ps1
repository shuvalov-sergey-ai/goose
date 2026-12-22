<#
.SYNOPSIS
    Build a slim goose CLI binary containing only the selected DB drivers.
.DESCRIPTION
    Downloads github.com/pressly/goose/v3 at the specified version via Go module cache
    (no git required), excludes unneeded DB drivers via build tags, strips debug symbols
    (-s -w -trimpath), and builds goose.exe.
    Selecting azuresql also includes mssql, because driver_azuresql.go requires !no_mssql.
    Pass -Upx to compress the built binary with upx --best (requires upx in PATH; off by default).
.PARAMETER Upx
    Compress the built binary with upx --best. Requires upx in PATH. Off by default.
.EXAMPLE
    .\build-goose.ps1
.EXAMPLE
    .\build-goose.ps1 -Version v3.30.2 -Drivers postgres,mssql -OutFile .\goose.exe
.EXAMPLE
    .\build-goose.ps1 -Upx
#>
[CmdletBinding()]
param(
    [string]$Version = "v3.30.2",
    [string[]]$Drivers = @("postgres"),
    [string]$GoOS = "windows",
    [string]$GoArch = "amd64",
    [string]$OutFile = "",
    [switch]$Upx
)

$ErrorActionPreference = "Stop"

$AllDrivers = @("azuresql", "clickhouse", "libsql", "mssql", "mysql", "postgres", "sqlite3", "vertica", "ydb")

if (-not (Get-Command go -ErrorAction SilentlyContinue)) {
    throw "'go' is not found in PATH. Install Go from https://go.dev/dl/"
}

if ($Upx -and -not (Get-Command upx -ErrorAction SilentlyContinue)) {
    throw "'upx' is not found in PATH. Install UPX (https://upx.github.io/) or omit -Upx."
}

$KeepDrivers = @(
    $Drivers |
        ForEach-Object { $_ -split "," } |
        ForEach-Object { $_.Trim().ToLowerInvariant() } |
        Where-Object { $_ } |
        Select-Object -Unique
)
if ($KeepDrivers.Count -eq 0) {
    throw "Specify at least one driver. Valid drivers: $($AllDrivers -join ', ')"
}
foreach ($d in $KeepDrivers) {
    if ($AllDrivers -notcontains $d) {
        throw "Unknown driver '$d'. Valid drivers: $($AllDrivers -join ', ')"
    }
}

# azuresql is compiled only when both !no_mssql and !no_azuresql are set.
if (($KeepDrivers -contains "azuresql") -and ($KeepDrivers -notcontains "mssql")) {
    $KeepDrivers += "mssql"
}
$KeepDrivers = @($AllDrivers | Where-Object { $KeepDrivers -contains $_ })

$ExcludeTags = @($AllDrivers | Where-Object { $KeepDrivers -notcontains $_ } | ForEach-Object { "no_$_" })
$TagsArg = $ExcludeTags -join " "

if ([string]::IsNullOrWhiteSpace($OutFile)) {
    $ext = if ($GoOS -eq "windows") { ".exe" } else { "" }
    $slug = $KeepDrivers -join "-"
    $OutFile = Join-Path (Get-Location) "goose-$slug-$GoOS-$GoArch$ext"
} elseif (-not [System.IO.Path]::IsPathRooted($OutFile)) {
    $OutFile = Join-Path (Get-Location) $OutFile
}

$OutDir = Split-Path -Parent $OutFile
if ($OutDir -and -not (Test-Path $OutDir)) {
    New-Item -ItemType Directory -Path $OutDir -Force | Out-Null
}

Write-Host "Downloading github.com/pressly/goose/v3@$Version..."
$modJson = go mod download -json "github.com/pressly/goose/v3@$Version"
if ($LASTEXITCODE -ne 0) {
    throw "go mod download failed with exit code $LASTEXITCODE"
}
$modInfo = $modJson | ConvertFrom-Json
$modDir = $modInfo.Dir
if (-not $modDir -or -not (Test-Path $modDir)) {
    throw "Failed to resolve downloaded module directory."
}

Write-Host "Building goose $Version for $GoOS/$GoArch"
Write-Host "  included drivers : $($KeepDrivers -join ', ')"
$TagsDisplay = if ([string]::IsNullOrWhiteSpace($TagsArg)) { "<none>" } else { $TagsArg }
Write-Host "  build tags       : $TagsDisplay"
Write-Host "  output           : $OutFile"

$prevCgo = $env:CGO_ENABLED
$prevOs = $env:GOOS
$prevArch = $env:GOARCH

Push-Location $modDir
try {
    $env:CGO_ENABLED = "0"
    $env:GOOS = $GoOS
    $env:GOARCH = $GoArch

    $argsList = @(
        "build",
        "-trimpath"
    )
    if (-not [string]::IsNullOrWhiteSpace($TagsArg)) {
        $argsList += @("-tags", $TagsArg)
    }
    $argsList += @(
        "-ldflags", "-s -w -X main.version=$Version",
        "-o", $OutFile,
        "./cmd/goose"
    )
    & go @argsList
    if ($LASTEXITCODE -ne 0) {
        throw "go build failed with exit code $LASTEXITCODE"
    }
}
finally {
    Pop-Location
    $env:CGO_ENABLED = $prevCgo
    $env:GOOS = $prevOs
    $env:GOARCH = $prevArch
}

$item = Get-Item $OutFile
if ($Upx) {
    $beforeBytes = $item.Length
    $beforeMib = [Math]::Round($beforeBytes / 1MB, 2)
    Write-Host "Uncompressed: $($item.FullName) ($beforeMib MiB / $beforeBytes bytes)"
    Write-Host "Compressing with upx --best..."
    & upx --best $OutFile
    if ($LASTEXITCODE -ne 0) {
        throw "upx --best failed with exit code $LASTEXITCODE"
    }
    $item = Get-Item $OutFile
}

$mib = [Math]::Round($item.Length / 1MB, 2)
Write-Host "Done: $($item.FullName) ($mib MiB / $($item.Length) bytes)"
