<#
.SYNOPSIS
    Removes the Bicep mini landing zone and purges its soft-deleted Key Vaults.

.EXAMPLE
    ./destroy.ps1              # deletes the Deployment Stack and everything it manages
.EXAMPLE
    ./destroy.ps1 -NoStack     # deployed with -NoStack: deletes the three resource groups
#>
[CmdletBinding()]
param(
    [string]$Name = 'mini-lz-bicep',
    [string]$NamePrefix = 'lzbicep',
    [switch]$NoStack
)

$ErrorActionPreference = 'Stop'

az account show -o none
if ($LASTEXITCODE) { throw 'Not logged in. Run "az login" first.' }

if ($NoStack) {
    # Spokes first, then the hub (it hosts the shared private DNS zones).
    foreach ($rg in "rg-$NamePrefix-app", "rg-$NamePrefix-data", "rg-$NamePrefix-hub") {
        if ((az group exists --name $rg) -eq 'true') {
            Write-Host "Deleting $rg ..." -ForegroundColor Cyan
            az group delete --name $rg --yes
        }
    }
}
else {
    Write-Host "Deleting deployment stack $Name and all resources it manages ..." -ForegroundColor Cyan
    az stack sub delete --name $Name --action-on-unmanage deleteAll --yes
    if ($LASTEXITCODE) { throw 'Stack deletion failed' }
}

# Key Vaults are soft-deleted; purge them so the names are free for the next deployment.
$vaults = az keyvault list-deleted --resource-type vault --query "[?starts_with(name, 'kv-$NamePrefix-')].name" -o tsv
foreach ($vault in $vaults | Where-Object { $_ }) {
    Write-Host "Purging soft-deleted Key Vault $vault ..." -ForegroundColor Cyan
    az keyvault purge --name $vault
}
