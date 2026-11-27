<#
.SYNOPSIS
Creates the sync service in Azure, on free tiers only. Safe to run again.

.DESCRIPTION
Creates, unless they already exist:
  - a resource group
  - a Cosmos DB account on the FREE TIER (1000 RU/s and 25 GB, permanently),
    with one database of 1000 RU/s shared by its two containers
  - a Static Web App on the Free plan, whose managed Functions are the API
  - the API's settings: the Cosmos endpoint and key, and a token secret
  - a monthly budget that emails you as soon as anything is charged

It stops before creating anything that would bill: if the subscription's
one free-tier Cosmos account is already in use elsewhere, or if Azure does
not confirm the new account as free tier.

Then run deploy.ps1 to publish the API.

.EXAMPLE
az login
.\provision.ps1 -BudgetEmail you@example.com
#>
[CmdletBinding()]
param(
    # Where the budget alert is sent.
    [Parameter(Mandatory = $true)]
    [string] $BudgetEmail,

    [string] $ResourceGroup = 'iptv-sync',

    # Cosmos DB's region. Keep it the same as the Static Web App's: data
    # moving between regions is billed, however little of it there is.
    [string] $Location = 'eastus2',

    # Static Web Apps run in only a few regions: westus2, centralus,
    # eastus2, westeurope, eastasia. West Europe refused new customers in
    # November 2026.
    [string] $StaticWebAppLocation = 'eastus2',

    [string] $StaticWebAppName = 'iptv-sync',

    # Monthly, in the subscription's billing currency.
    [int] $BudgetAmount = 1,

    # Defaults to the subscription az is signed in to.
    [string] $SubscriptionId
)

$ErrorActionPreference = 'Stop'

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

function Invoke-Az {
    $output = & $az @args
    if ($LASTEXITCODE -ne 0) { throw "az $($args -join ' ') failed." }
    return $output
}

function Write-Step([string] $message) {
    Write-Host ''
    Write-Host "== $message" -ForegroundColor Cyan
}

if ($SubscriptionId) {
    Invoke-Az account set --subscription $SubscriptionId | Out-Null
}
$account = (Invoke-Az account show -o json | Out-String) | ConvertFrom-Json
$subscription = $account.id
Write-Host "Subscription: $($account.name) ($subscription)"

# Cosmos account names are global. One derived from the subscription is the
# same on every run, so running this again finds what it made last time.
$cosmosName = 'iptv-sync-' + $subscription.Substring(0, 8).ToLower()
$database = 'iptv'

Write-Step 'Registering resource providers'
foreach ($namespace in 'Microsoft.DocumentDB', 'Microsoft.Web', 'Microsoft.Consumption') {
    Invoke-Az provider register --namespace $namespace --wait | Out-Null
}

Write-Step "Resource group $ResourceGroup"
# A group's region only says where its metadata is kept, and cannot change,
# so one that already exists is used wherever it is.
$hasGroup = Invoke-Az group exists --name $ResourceGroup
if ($hasGroup -ne 'true') {
    Invoke-Az group create --name $ResourceGroup --location $Location -o none
}

Write-Step "Cosmos DB account $cosmosName (free tier)"
$existing = Invoke-Az cosmosdb list --resource-group $ResourceGroup --query "[?name=='$cosmosName'].name" -o tsv
if (-not $existing) {
    # A subscription has one free-tier account. A second would be billed in
    # full, so a free tier already used elsewhere stops the script here.
    $freeElsewhere = Invoke-Az cosmosdb list --query "[?enableFreeTier].name" -o tsv
    if ($freeElsewhere) {
        throw "This subscription's free-tier Cosmos DB account is already used by: $freeElsewhere. Stopping, since another account would be billed."
    }
    Write-Host 'Creating the account. This takes several minutes.'
    Invoke-Az cosmosdb create `
        --name $cosmosName `
        --resource-group $ResourceGroup `
        --enable-free-tier true `
        --default-consistency-level Session `
        --locations regionName=$Location failoverPriority=0 isZoneRedundant=False `
        -o none
}
$freeTier = Invoke-Az cosmosdb show --name $cosmosName --resource-group $ResourceGroup --query enableFreeTier -o tsv
if ($freeTier -ne 'true') {
    throw "$cosmosName is not on the free tier, and would be billed. Delete it in the portal before running this again."
}
Write-Host 'Free tier confirmed.'

Write-Step "Database $database (1000 RU/s, shared)"
$hasDatabase = Invoke-Az cosmosdb sql database exists --account-name $cosmosName --resource-group $ResourceGroup --name $database
if ($hasDatabase -ne 'true') {
    # Exactly the free allowance. Throughput is on the database, not the
    # containers, so adding a container never adds to the bill.
    Invoke-Az cosmosdb sql database create `
        --account-name $cosmosName `
        --resource-group $ResourceGroup `
        --name $database `
        --throughput 1000 `
        -o none
}

Write-Step 'Containers'
# Indexing only what is queried makes every write cheaper. Records are
# looked up by id and pulled in _ts order; a password hash is only ever read
# by id, which Cosmos indexes regardless.
$policies = @{
    records = '{"indexingMode":"consistent","includedPaths":[{"path":"/_ts/?"}],"excludedPaths":[{"path":"/*"}]}'
    auth    = '{"indexingMode":"consistent","includedPaths":[],"excludedPaths":[{"path":"/*"}]}'
}
foreach ($container in 'records', 'auth') {
    $hasContainer = Invoke-Az cosmosdb sql container exists --account-name $cosmosName --resource-group $ResourceGroup --database-name $database --name $container
    if ($hasContainer -eq 'true') {
        Write-Host "$container exists."
        continue
    }
    # Written to a file: Windows PowerShell mangles quotes passed to az.
    $policyFile = Join-Path $env:TEMP "iptv-sync-$container-index.json"
    Set-Content -Path $policyFile -Value $policies[$container] -Encoding Ascii
    Invoke-Az cosmosdb sql container create `
        --account-name $cosmosName `
        --resource-group $ResourceGroup `
        --database-name $database `
        --name $container `
        --partition-key-path /user `
        --idx "@$policyFile" `
        -o none
    Remove-Item $policyFile
    Write-Host "$container created."
}

Write-Step "Static Web App $StaticWebAppName (Free plan)"
$hasSite = Invoke-Az staticwebapp list --resource-group $ResourceGroup --query "[?name=='$StaticWebAppName'].name" -o tsv
if (-not $hasSite) {
    Invoke-Az staticwebapp create `
        --name $StaticWebAppName `
        --resource-group $ResourceGroup `
        --location $StaticWebAppLocation `
        --sku Free `
        -o none
}
$sku = Invoke-Az staticwebapp show --name $StaticWebAppName --resource-group $ResourceGroup --query sku.name -o tsv
if ($sku -ne 'Free') {
    throw "$StaticWebAppName is on the $sku plan, which is billed. Change it to Free in the portal."
}

Write-Step 'API settings'
$endpoint = Invoke-Az cosmosdb show --name $cosmosName --resource-group $ResourceGroup --query documentEndpoint -o tsv
$key = Invoke-Az cosmosdb keys list --name $cosmosName --resource-group $ResourceGroup --type keys --query primaryMasterKey -o tsv
# The token secret is kept across runs: a new one would sign every device
# out.
$secret = $null
# A site with no settings yet may answer this with an error; that only means
# there is no secret to keep.
$previous = $ErrorActionPreference
$ErrorActionPreference = 'Continue'
$listed = & $az staticwebapp appsettings list --name $StaticWebAppName --resource-group $ResourceGroup -o json
$listedOk = $LASTEXITCODE -eq 0
$ErrorActionPreference = $previous
if ($listedOk -and $listed) {
    $settings = ($listed | Out-String) | ConvertFrom-Json
    if ($settings.properties -and $settings.properties.TOKEN_SECRET) {
        $secret = $settings.properties.TOKEN_SECRET
    }
}
if (-not $secret) {
    $bytes = New-Object byte[] 48
    [System.Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($bytes)
    $secret = [Convert]::ToBase64String($bytes)
}
Invoke-Az staticwebapp appsettings set `
    --name $StaticWebAppName `
    --resource-group $ResourceGroup `
    --setting-names "COSMOS_ENDPOINT=$endpoint" "COSMOS_KEY=$key" "COSMOS_DATABASE=$database" "TOKEN_SECRET=$secret" `
    -o none
Write-Host 'Set COSMOS_ENDPOINT, COSMOS_KEY, COSMOS_DATABASE and TOKEN_SECRET.'

Write-Step "Budget alert ($BudgetAmount a month, to $BudgetEmail)"
# Alerts at 1% of the budget, so the first penny charged is reported, and
# again at the whole of it. Azure budgets warn; they do not stop spending.
$start = (Get-Date -Day 1).ToString('yyyy-MM-01')
$budget = @{
    properties = @{
        category      = 'Cost'
        amount        = $BudgetAmount
        timeGrain     = 'Monthly'
        timePeriod    = @{ startDate = $start }
        # Only this service's own resource group. Without it the budget counts
        # everything else in the subscription too, and warns about charges
        # this service has nothing to do with.
        filter        = @{
            dimensions = @{
                name     = 'ResourceGroupName'
                operator = 'In'
                values   = @($ResourceGroup)
            }
        }
        notifications = @{
            anyCharge = @{
                enabled       = $true
                operator      = 'GreaterThan'
                threshold     = 1
                contactEmails = @($BudgetEmail)
            }
            wholeBudget = @{
                enabled       = $true
                operator      = 'GreaterThanOrEqualTo'
                threshold     = 100
                contactEmails = @($BudgetEmail)
            }
        }
    }
}
$budgetFile = Join-Path $env:TEMP 'iptv-sync-budget.json'
$budget | ConvertTo-Json -Depth 6 | Set-Content -Path $budgetFile -Encoding Ascii
try {
    Invoke-Az rest `
        --method put `
        --url "https://management.azure.com/subscriptions/$subscription/providers/Microsoft.Consumption/budgets/iptv-sync?api-version=2023-05-01" `
        --body "@$budgetFile" `
        -o none
    Write-Host 'Budget set.'
} catch {
    Write-Warning 'Could not create the budget; some subscription types do not support them. Set one up in Cost Management in the portal.'
} finally {
    Remove-Item $budgetFile -ErrorAction SilentlyContinue
}

$hostname = Invoke-Az staticwebapp show --name $StaticWebAppName --resource-group $ResourceGroup --query defaultHostname -o tsv
Write-Step 'Done'
Write-Host "Service address: https://$hostname"
Write-Host "Next: .\deploy.ps1 -ResourceGroup $ResourceGroup -StaticWebAppName $StaticWebAppName"
