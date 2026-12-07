<#
.SYNOPSIS
    Removes everything the Terraform mini landing zone created (Key Vaults are purged).
#>
[CmdletBinding()]
param(
    [switch]$AutoApprove
)

$ErrorActionPreference = 'Stop'
Push-Location $PSScriptRoot
try {
    $env:ARM_SUBSCRIPTION_ID = az account show --query id -o tsv
    if (-not $env:ARM_SUBSCRIPTION_ID) { throw 'Not logged in. Run "az login" first.' }

    $tfArgs = @('-input=false')
    if ($AutoApprove) { $tfArgs += '-auto-approve' }
    terraform destroy @tfArgs
    if ($LASTEXITCODE) { throw 'terraform destroy failed' }
}
finally {
    Pop-Location
}
