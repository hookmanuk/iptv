<#
.SYNOPSIS
Publishes the sync API to the Static Web App that provision.ps1 created.

.EXAMPLE
.\deploy.ps1
#>
[CmdletBinding()]
param(
    [string] $ResourceGroup = 'iptv-sync',
    [string] $StaticWebAppName = 'iptv-sync',

    # Keep in step with platform.apiRuntime in app/staticwebapp.config.json.
    [string] $NodeVersion = '22'
)

$ErrorActionPreference = 'Stop'
$root = $PSScriptRoot

# A terminal opened before the CLI was installed or upgraded cannot see it
# on its PATH, so its install folders are tried too.
$az = Get-Command az -ErrorAction SilentlyContinue | Select-Object -ExpandProperty Source -First 1
if (-not $az) {
    $az = @(
        "$env:ProgramFiles\Microsoft SDKs\Azure\CLI2\wbin\az.cmd",
        "${env:ProgramFiles(x86)}\Microsoft SDKs\Azure\CLI2\wbin\az.cmd"
    ) | Where-Object { Test-Path $_ } | Select-Object -First 1
}
if (-not $az) { throw 'The Azure CLI is not installed: https://aka.ms/installazurecliwindows' }

function Invoke-Native {
    $command = $args[0]
    $rest = @()
    if ($args.Count -gt 1) { $rest = $args[1..($args.Count - 1)] }
    & $command @rest
    if ($LASTEXITCODE -ne 0) { throw "$($args -join ' ') failed." }
}

Write-Host '== Testing the API'
Push-Location (Join-Path $root 'api')
try {
    Invoke-Native npm ci --omit=dev --no-fund --no-audit
    Invoke-Native node --test
} finally {
    Pop-Location
}

Write-Host '== Publishing'
$token = & $az staticwebapp secrets list --name $StaticWebAppName --resource-group $ResourceGroup --query properties.apiKey -o tsv
if ($LASTEXITCODE -ne 0 -or -not $token) {
    throw "Could not read the deployment token for $StaticWebAppName. Run provision.ps1 first."
}
Invoke-Native npx --yes '@azure/static-web-apps-cli@2' deploy (Join-Path $root 'app') `
    --api-location (Join-Path $root 'api') `
    --api-language node `
    --api-version $NodeVersion `
    --deployment-token $token `
    --env production

$hostname = & $az staticwebapp show --name $StaticWebAppName --resource-group $ResourceGroup --query defaultHostname -o tsv
Write-Host ''
Write-Host "== Checking https://$hostname/api/sync"
# Without a token the API should answer 401, which shows it is up.
try {
    Invoke-WebRequest -Uri "https://$hostname/api/sync" -UseBasicParsing | Out-Null
    Write-Warning 'The API answered without a token, which it should not.'
} catch {
    $status = $_.Exception.Response.StatusCode.value__
    if ($status -eq 401) {
        Write-Host 'The API is up.'
    } else {
        Write-Warning "The API answered $status. It can take a minute to start after a deploy; try the address again shortly."
    }
}
