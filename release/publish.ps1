<#
.SYNOPSIS
    Bumps the version, builds the release APK, and publishes both to Azure.

.DESCRIPTION
    Runs the whole release in one go:

      1. Bumps version: in pubspec.yaml and release/version.json together.
      2. Runs the test suite (run with -RunTests).
      3. Builds the release APK.
      4. Zips the APK.
      5. Uploads the archive, then version.json.

    The app downloads the archive and unpacks it before installing. An APK
    stores its native libraries uncompressed, so zipping it takes a large slice
    off every device's download.

    The packages are uploaded before the manifest on purpose: a manifest that
    advertises a build the packages do not yet contain sends devices to the
    old one.

    If the tests or the build fail, the version bump is rolled back so the
    working tree is not left claiming a build that was never published.

.PARAMETER Part
    Which part of x.y.z to raise: patch (default), minor, or major. The build
    number after the + always goes up by one, and is what the app compares.

.PARAMETER Version
    Sets x.y.z explicitly instead of raising a part of it.

.PARAMETER Notes
    The "what changed" line shown in the app's Settings screen. Keeps the
    existing note if omitted.

.PARAMETER RunTests
    Runs the test suite before building.

.PARAMETER SkipUpload
    Bumps and builds without publishing. Useful for a dry run.

.PARAMETER TmdbReadAccessToken
    TMDB API Read Access Token compiled into the app. Defaults to the
    TMDB_READ_ACCESS_TOKEN environment variable.

.PARAMETER TmdbApiKey
    Legacy TMDB API key used only when no read access token is supplied.
    Defaults to the TMDB_API_KEY environment variable.

.EXAMPLE
    .\release\publish.ps1 -Notes "Fixes resume on long series."

.EXAMPLE
    .\release\publish.ps1 -Part minor -Notes "Adds movies and series."
#>
[CmdletBinding()]
param(
    [ValidateSet('patch', 'minor', 'major')]
    [string]$Part = 'patch',

    [ValidatePattern('^\d+\.\d+\.\d+$')]
    [string]$Version,

    [string]$Notes,

    [switch]$RunTests,

    [switch]$SkipUpload,

    [string]$TmdbReadAccessToken = $env:TMDB_READ_ACCESS_TOKEN,

    [string]$TmdbApiKey = $env:TMDB_API_KEY
)

$ErrorActionPreference = 'Stop'

$root = Split-Path -Parent $PSScriptRoot
$pubspecPath = Join-Path $root 'pubspec.yaml'
$manifestPath = Join-Path $root 'release\version.json'
$apkPath = Join-Path $root 'build\app\outputs\flutter-apk\app-release.apk'
$zipPath = Join-Path $root 'build\app\outputs\flutter-apk\app-release.zip'

$account = 'hookmanstatic'
$container = 'html'

function Read-Utf8([string]$Path) {
    # Get-Content would decode as the system codepage and mangle any non-ASCII
    # character in these files, which then gets written back double-encoded.
    return [System.IO.File]::ReadAllText($Path)
}

function Write-Utf8NoBom([string]$Path, [string]$Text) {
    # Set-Content would write the system codepage, and Out-File a BOM; neither
    # is safe for files the Dart and Azure tooling read back.
    [System.IO.File]::WriteAllText($Path, $Text, (New-Object System.Text.UTF8Encoding($false)))
}

function Invoke-Step([string]$Description, [scriptblock]$Action) {
    Write-Host ""
    Write-Host "==> $Description" -ForegroundColor Cyan
    & $Action
    if ($LASTEXITCODE -ne 0) {
        throw "$Description failed with exit code $LASTEXITCODE."
    }
}

if (-not (Get-Command flutter -ErrorAction SilentlyContinue)) {
    throw 'flutter was not found on PATH.'
}
# A terminal opened before the Azure CLI was installed or upgraded cannot see
# it on its PATH, so its install folders are tried too.
$az = Get-Command az -ErrorAction SilentlyContinue | Select-Object -ExpandProperty Source -First 1
if (-not $az) {
    $az = @(
        "$env:ProgramFiles\Microsoft SDKs\Azure\CLI2\wbin\az.cmd",
        "${env:ProgramFiles(x86)}\Microsoft SDKs\Azure\CLI2\wbin\az.cmd"
    ) | Where-Object { Test-Path $_ } | Select-Object -First 1
}
if (-not $az) { throw 'az was not found on PATH or in its install folder.' }
if (-not (Test-Path $pubspecPath)) { throw "No pubspec.yaml at $pubspecPath." }
if (-not (Test-Path $manifestPath)) { throw "No manifest at $manifestPath." }

Push-Location $root
try {
    # --- Work out the new version -------------------------------------------
    $pubspecText = Read-Utf8 $pubspecPath
    $pattern = '(?m)^version:\s*(\d+)\.(\d+)\.(\d+)\+(\d+)\s*$'
    $match = [regex]::Match($pubspecText, $pattern)
    if (-not $match.Success) {
        throw 'Could not find a "version: x.y.z+n" line in pubspec.yaml.'
    }

    $major = [int]$match.Groups[1].Value
    $minor = [int]$match.Groups[2].Value
    $patch = [int]$match.Groups[3].Value
    $build = [int]$match.Groups[4].Value
    $oldVersion = "$major.$minor.$patch+$build"

    if ($Version) {
        $newVersion = $Version
    }
    else {
        switch ($Part) {
            'major' { $newVersion = "$($major + 1).0.0" }
            'minor' { $newVersion = "$major.$($minor + 1).0" }
            'patch' { $newVersion = "$major.$minor.$($patch + 1)" }
        }
    }
    # The build number is what the app compares, so it always goes up.
    $newBuild = $build + 1

    $manifest = Read-Utf8 $manifestPath | ConvertFrom-Json
    if ($Notes) {
        $newNotes = $Notes
    }
    else {
        $newNotes = $manifest.notes
        Write-Warning "No -Notes given; keeping: $newNotes"
    }

    Write-Host "Version $oldVersion -> $newVersion+$newBuild" -ForegroundColor Green

    # --- Write both files together ------------------------------------------
    $originalPubspec = $pubspecText
    $originalManifest = Read-Utf8 $manifestPath

    Write-Utf8NoBom $pubspecPath ([regex]::Replace($pubspecText, $pattern, "version: $newVersion+$newBuild"))
    $release = [ordered]@{
        version = $newVersion
        build   = $newBuild
        notes   = $newNotes
    }
    # ConvertTo-Json pads after the colon in Windows PowerShell; trim it back.
    $json = ($release | ConvertTo-Json -Depth 3) -replace '(?m)^(\s*"[^"]+"):\s+', '$1: '
    Write-Utf8NoBom $manifestPath ($json + "`n")

    try {
        if ($RunTests) {
            # Also checks that the two files above agree with each other.
            Invoke-Step 'Running tests' { flutter test }
        }
        $buildArguments = @('build', 'apk', '--release')
        if ($TmdbReadAccessToken) {
            $buildArguments += "--dart-define=TMDB_READ_ACCESS_TOKEN=$TmdbReadAccessToken"
        }
        elseif ($TmdbApiKey) {
            $buildArguments += "--dart-define=TMDB_API_KEY=$TmdbApiKey"
        }
        Invoke-Step 'Building release APK' { flutter @buildArguments }
    }
    catch {
        Write-Warning 'Rolling the version bump back.'
        Write-Utf8NoBom $pubspecPath $originalPubspec
        Write-Utf8NoBom $manifestPath $originalManifest
        throw
    }

    if (-not (Test-Path $apkPath)) { throw "No APK at $apkPath." }
    $apkSize = [math]::Round((Get-Item $apkPath).Length / 1MB, 1)
    Write-Host "APK is $apkSize MB." -ForegroundColor Green

    # --- Zip it: this is what devices actually download ---------------------
    Write-Host ""
    Write-Host '==> Zipping the APK' -ForegroundColor Cyan
    if (Test-Path $zipPath) { Remove-Item $zipPath -Force }
    Compress-Archive -Path $apkPath -DestinationPath $zipPath -CompressionLevel Optimal
    if (-not (Test-Path $zipPath)) { throw "No archive at $zipPath." }
    $zipSize = [math]::Round((Get-Item $zipPath).Length / 1MB, 1)
    $saved = [math]::Round(100 - (100 * $zipSize / $apkSize))
    Write-Host "Archive is $zipSize MB, $saved% smaller." -ForegroundColor Green

    if ($SkipUpload) {
        Write-Host ""
        Write-Host 'Skipping upload (-SkipUpload).' -ForegroundColor Yellow
        return
    }

    # --- Publish: packages first, then the manifest that points at them -----
    Invoke-Step 'Uploading app-release.zip' {
        & $az storage blob upload `
            --account-name $account `
            --container-name $container `
            --name iptv/app-release.zip `
            --file $zipPath `
            --content-type application/zip `
            --overwrite `
            --auth-mode key `
            --only-show-errors
    }

    #Kept for copies installed before releases were zipped, which still ask
    #for the plain package.
    Invoke-Step 'Uploading app-release.apk' {
        & $az storage blob upload `
            --account-name $account `
            --container-name $container `
            --name iptv/app-release.apk `
            --file $apkPath `
            --content-type application/vnd.android.package-archive `
            --overwrite `
            --auth-mode key `
            --only-show-errors
    }

    Invoke-Step 'Uploading version.json' {
        & $az storage blob upload `
            --account-name $account `
            --container-name $container `
            --name iptv/version.json `
            --file $manifestPath `
            --content-type application/json `
            --overwrite `
            --auth-mode key `
            --only-show-errors
    }

    Write-Host ""
    Write-Host "Published $newVersion+$newBuild" -ForegroundColor Green
    Write-Host "  https://$account.blob.core.windows.net/$container/iptv/app-release.zip"
    Write-Host "  https://$account.blob.core.windows.net/$container/iptv/version.json"
    Write-Host ""
    Write-Host 'Commit the version bump when you are happy with it.' -ForegroundColor Yellow
}
finally {
    Pop-Location
}
