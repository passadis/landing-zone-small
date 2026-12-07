<#
.SYNOPSIS
    Deploys the Bicep mini landing zone into the current Azure CLI subscription.

.DESCRIPTION
    By default the deployment is wrapped in a subscription-scoped Deployment Stack, so the
    whole landing zone can later be removed as one unit (destroy.ps1), much like
    `terraform destroy`. Use -NoStack for a plain `az deployment sub create`.

.EXAMPLE
    ./deploy.ps1 -Preview                      # what-if only
.EXAMPLE
    ./deploy.ps1                               # deploy as a Deployment Stack
.EXAMPLE
    ./deploy.ps1 -Location northeurope -AdminSshSourceCidr 203.0.113.10/32
#>
[CmdletBinding()]
param(
    [string]$Location = 'westeurope',
    [string]$AdminSshSourceCidr = '',
    [string]$Name = 'mini-lz-bicep',
    [switch]$Preview,
    [switch]$NoStack
)

$ErrorActionPreference = 'Stop'
Push-Location $PSScriptRoot
try {
    $subscription = az account show --query '{id:id, name:name}' -o json | ConvertFrom-Json
    if (-not $subscription) { throw 'Not logged in. Run "az login" first.' }
    Write-Host "Subscription: $($subscription.name) ($($subscription.id))" -ForegroundColor Cyan

    # 1. SSH key pair. Bicep cannot generate keys (Terraform uses the tls provider), so we
    #    create one locally; the private key never leaves this folder.
    $keyPath = Join-Path $PSScriptRoot '.ssh/lz_bicep'
    if (-not (Test-Path $keyPath)) {
        New-Item -ItemType Directory -Force -Path (Split-Path $keyPath) | Out-Null
        $noPassphrase = if ($PSVersionTable.PSVersion -ge [version]'7.3') { '' } else { '""' }
        ssh-keygen -q -t rsa -b 4096 -f $keyPath -N $noPassphrase -C 'mini-lz-bicep'
        if ($LASTEXITCODE) { throw 'ssh-keygen failed' }
    }

    # 2. Values that main.bicepparam reads with readEnvironmentVariable().
    $env:LZ_LOCATION = $Location
    $env:LZ_SSH_PUBLIC_KEY = (Get-Content "$keyPath.pub" -Raw).Trim()
    $env:LZ_ADMIN_SSH_CIDR = $AdminSshSourceCidr

    $common = @('--location', $Location, '--template-file', 'main.bicep', '--parameters', 'main.bicepparam')

    if ($Preview) {
        az deployment sub what-if --name $Name @common
        if ($LASTEXITCODE) { throw 'what-if failed' }
        return
    }

    # 3. Deploy.
    if ($NoStack) {
        az deployment sub create --name $Name @common -o none
        if ($LASTEXITCODE) { throw 'Deployment failed' }
        $outputs = az deployment sub show --name $Name --query properties.outputs -o json | ConvertFrom-Json
    }
    else {
        az stack sub create --name $Name @common --action-on-unmanage deleteAll --deny-settings-mode none --yes -o none
        if ($LASTEXITCODE) { throw 'Deployment failed' }
        $outputs = az stack sub show --name $Name --query outputs -o json | ConvertFrom-Json
    }

    foreach ($output in $outputs.PSObject.Properties) {
        Write-Host "`n$($output.Name):" -ForegroundColor Cyan
        $output.Value.value | ConvertTo-Json -Depth 5
    }
    Write-Host "`nOpen $($outputs.demoUrl.value)  (allow 3-5 minutes for cloud-init and role assignments)." -ForegroundColor Green
}
finally {
    Pop-Location
}
