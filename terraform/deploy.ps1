<#
.SYNOPSIS
    Deploys the Terraform mini landing zone into the current Azure CLI subscription.

.EXAMPLE
    ./deploy.ps1 -Preview                      # terraform plan only
.EXAMPLE
    ./deploy.ps1                               # plan + apply (asks for confirmation)
.EXAMPLE
    ./deploy.ps1 -Location northeurope -AdminSshSourceCidr 203.0.113.10/32 -AutoApprove
#>
[CmdletBinding()]
param(
    [string]$Location = 'westeurope',
    [string]$AdminSshSourceCidr,
    [switch]$Preview,
    [switch]$AutoApprove
)

$ErrorActionPreference = 'Stop'
Push-Location $PSScriptRoot
try {
    $subscription = az account show --query '{id:id, name:name}' -o json | ConvertFrom-Json
    if (-not $subscription) { throw 'Not logged in. Run "az login" first.' }
    $env:ARM_SUBSCRIPTION_ID = $subscription.id
    Write-Host "Subscription: $($subscription.name) ($($subscription.id))" -ForegroundColor Cyan

    $tfArgs = @('-input=false', "-var=location=$Location")
    if ($AdminSshSourceCidr) { $tfArgs += "-var=admin_ssh_source_cidr=$AdminSshSourceCidr" }

    terraform init -input=false
    if ($LASTEXITCODE) { throw 'terraform init failed' }

    if ($Preview) {
        terraform plan @tfArgs
        if ($LASTEXITCODE) { throw 'terraform plan failed' }
        return
    }

    if ($AutoApprove) { $tfArgs += '-auto-approve' }
    terraform apply @tfArgs
    if ($LASTEXITCODE) { throw 'terraform apply failed' }

    terraform output
    Write-Host "`nOpen $(terraform output -raw demo_url)  (allow 3-5 minutes for cloud-init and role assignments)." -ForegroundColor Green
}
finally {
    Pop-Location
}
