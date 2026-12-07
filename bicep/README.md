# Mini Landing Zone: Bicep

See the [root README](../README.md) for the architecture and the Terraform-vs-Bicep comparison.

## Deploy

```powershell
az login
./deploy.ps1 -Preview          # az deployment sub what-if
./deploy.ps1                   # deploys as a subscription Deployment Stack
./deploy.ps1 -NoStack          # plain az deployment sub create instead
./deploy.ps1 -AdminSshSourceCidr "<your-public-ip>/32"   # also allow SSH to the hub VM
```

`deploy.ps1` creates an SSH key pair in `.ssh/` (first run only) and passes values to [main.bicepparam](main.bicepparam) through environment variables (`LZ_LOCATION`, `LZ_SSH_PUBLIC_KEY`, `LZ_ADMIN_SSH_CIDR`).

Or run the steps yourself:

```powershell
$env:LZ_SSH_PUBLIC_KEY = Get-Content ~/.ssh/id_rsa.pub -Raw
az deployment sub what-if  --location westeurope --template-file main.bicep --parameters main.bicepparam
az stack sub create --name mini-lz-bicep --location westeurope --template-file main.bicep `
    --parameters main.bicepparam --action-on-unmanage deleteAll --deny-settings-mode none
```

## Remove

```powershell
./destroy.ps1                  # deletes the stack + everything it manages, purges Key Vaults
./destroy.ps1 -NoStack         # if you deployed with -NoStack
```

## Files

| Path | Purpose |
|---|---|
| [main.bicep](main.bicep) | Subscription scope: naming, address plan, NSG rules, resource groups, the 3 zones, peerings, DNS links, outputs |
| [main.bicepparam](main.bicepparam) | Parameter values |
| [modules/types.bicep](modules/types.bicep) | User-defined types (`nsgRule`, `zoneNames`, `privateDnsZoneIds`) |
| [modules/zone.bicep](modules/zone.bicep) | One resource group's content: composes the modules below and adds the VM's RBAC |
| [modules/network.bicep](modules/network.bicep) | VNet (private subnets) + NSG |
| [modules/keyVault.bicep](modules/keyVault.bicep) | RBAC Key Vault + secrets + private endpoint |
| [modules/storageAccount.bicep](modules/storageAccount.bicep) | Storage account + containers + private endpoint |
| [modules/linuxVm.bicep](modules/linuxVm.bicep) | Ubuntu VM with managed identity, static IP, optional public IP |
| [modules/privateEndpoint.bicep](modules/privateEndpoint.bicep) | Reusable private endpoint + DNS zone group |
| [modules/privateDnsZones.bicep](modules/privateDnsZones.bicep), [privateDnsLinks.bicep](modules/privateDnsLinks.bicep) | Shared private DNS in the hub, linked to every VNet |
| [modules/vnetPeering.bicep](modules/vnetPeering.bicep) | One direction of a peering |
| [cloud-init/](cloud-init/) | VM bootstrap templates with `__TOKEN__` placeholders |
| [app/workload.py](app/workload.py) | The demo web app / API that runs on every VM (same file as the Terraform one) |

## SSH (optional)

Deploy with `-AdminSshSourceCidr`, then use the `sshCommands` output (the key is `.ssh/lz_bicep`).

## Notes

* Secrets are written through Azure Resource Manager, so the deployer needs no Key Vault data-plane role. To change a secret by hand (for example with `az keyvault secret set`), give yourself `Key Vault Secrets Officer` on the vault first.
* `customData` cannot change on an existing VM. If you edit `cloud-init/` or `app/workload.py` after deploying, delete the VM before you redeploy.
