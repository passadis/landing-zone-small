# Mini Landing Zone: Terraform

See the [root README](../README.md) for the architecture and the Terraform-vs-Bicep comparison.

## Deploy

```powershell
az login
./deploy.ps1 -Preview          # terraform plan
./deploy.ps1                   # terraform apply
./deploy.ps1 -AdminSshSourceCidr "<your-public-ip>/32"   # also allow SSH to the hub VM
```

Or run the steps yourself:

```powershell
$env:ARM_SUBSCRIPTION_ID = az account show --query id -o tsv
terraform init
terraform plan
terraform apply
terraform output demo_url
```

Optional settings go in `terraform.tfvars` (copy [terraform.tfvars.example](terraform.tfvars.example)).

## Remove

```powershell
./destroy.ps1                  # terraform destroy (Key Vaults are purged)
```

## Files

| Path | Purpose |
|---|---|
| [versions.tf](versions.tf) | Terraform and provider versions, `azurerm` features, backend hint |
| [variables.tf](variables.tf) | Inputs: location, prefix, VM size, optional SSH CIDR, tags |
| [locals.tf](locals.tf) | Address plan, naming convention, NSG rules: the "design" of the landing zone |
| [main.tf](main.tf) | Resource groups, private DNS zones, the 3 `zone` modules, peerings, DNS links |
| [outputs.tf](outputs.tf) | Demo URL, names, SSH helper commands |
| [modules/zone/](modules/zone/) | One resource group's content: `network.tf`, `keyvault.tf`, `storage.tf`, `compute.tf` (VM + RBAC) |
| [cloud-init/](cloud-init/) | VM bootstrap templates (hub = nginx + workload, spokes = workload) |
| [app/workload.py](app/workload.py) | The demo web app / API that runs on every VM |

## SSH (optional)

Deploy with `-AdminSshSourceCidr`, then:

```powershell
terraform output -raw get_ssh_key_command | Invoke-Expression   # saves lz_tf_key from the hub Key Vault
terraform output ssh_commands
```

On Linux or macOS, run `chmod 600 lz_tf_key`. On Windows, OpenSSH may need the key's file permissions restricted to your own user.

## Notes

* The deployer gets `Key Vault Secrets Officer` on each vault because the `azurerm` provider writes secrets through the Key Vault data plane. A 90-second `time_sleep` covers RBAC propagation.
* State is local (`terraform.tfstate`) and contains the generated SSH private key. Keep it out of source control (see `.gitignore`), or use a remote backend.
