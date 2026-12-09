# Mini Landing Zone: Terraform vs Bicep

The same small Azure landing zone, built twice: once with **Terraform** ([terraform/](terraform/)) and once with **Bicep** ([bicep/](bicep/)).
Each solution is complete and self-contained. Both deploy a working demo website that shows, live, how the pieces are connected.

| | Terraform | Bicep |
|---|---|---|
| Resource groups | `rg-lztf-hub`, `rg-lztf-app`, `rg-lztf-data` | `rg-lzbicep-hub`, `rg-lzbicep-app`, `rg-lzbicep-data` |
| Address space | 10.10-10.12.0.0/16 | 10.20-10.22.0.0/16 |
| Accent colour on the demo page | purple | blue |

Different names and address spaces eventually mean that **both can run side by side in the same subscription**.

## What gets deployed now

Each of the 3 resource groups contains **1 VNet, 1 VM, 1 Key Vault, 1 Storage account**. Supporting resources (NSGs, NICs, private endpoints, a public IP, peerings, private DNS, role assignments) connect them:

```mermaid
flowchart LR
    user([Browser]) -- "HTTP :80" --> hubvm

    subgraph hub["rg-*-hub · platform · 10.x0.0.0/16"]
        hubvm["VM hub<br/>nginx reverse proxy<br/>public IP"]
        hubkv[("Key Vault<br/>platform-banner")]
        hubst[("Storage<br/>boot diagnostics of ALL VMs")]
        dns{{"Private DNS zones<br/>privatelink.vaultcore.azure.net<br/>privatelink.blob.core.windows.net"}}
    end

    subgraph app["rg-*-app · spoke · 10.x1.0.0/16"]
        appvm["VM app<br/>web page :8080"]
        appkv[("Key Vault<br/>welcome-message")]
        appst[("Storage<br/>content container")]
    end

    subgraph data["rg-*-data · spoke · 10.x2.0.0/16"]
        datavm["VM data<br/>product API :8080"]
        datakv[("Key Vault<br/>dataset-name")]
        datast[("Storage<br/>data container")]
    end

    hubvm -- "/  (VNet peering)" --> appvm
    hubvm -- "/api/*  (VNet peering)" --> datavm
    hubvm -. "managed identity + private endpoint" .-> hubkv & hubst
    appvm -. "managed identity + private endpoint" .-> appkv & appst
    datavm -. "managed identity + private endpoint" .-> datakv & datast
    appvm & datavm -. "boot diagnostics" .-> hubst
```

### How the services are connected

| Connection | How | What it demonstrates |
|---|---|---|
| Browser → hub VM | Standard public IP + NSG allowing only TCP 80 from the Internet | Single, controlled entry point |
| Hub → spoke VMs | Hub-and-spoke **VNet peering**. nginx proxies `/` to the app VM and `/api/*` to the data VM | Hub-and-spoke routing. Spokes are not peered with each other |
| Spoke NSGs | Allow 8080/22 **only from the hub address space**, deny all other VNet traffic | Network segmentation |
| VM → Key Vault / Storage | **System-assigned managed identity** + RBAC (`Key Vault Secrets User`, `Storage Blob Data Contributor`) | No passwords, keys or connection strings on any VM |
| Private connectivity | **Private endpoints** in every VNet, registered in **private DNS zones hosted in the hub** and linked to all VNets | PaaS traffic stays on the Microsoft backbone |
| No internet egress for spokes | Subnets are explicitly **private** (`defaultOutboundAccess = false`), and spoke VMs have no public IP | The spoke VMs reach Key Vault and Storage *only* through their private endpoints |
| Platform storage | Every VM writes **boot diagnostics** to the hub storage account | A shared platform service used by the workloads |
| Platform secrets | Hub Key Vault holds the platform banner (and, in Terraform, the VMs' SSH private key) | A central secret store |

### The demo application

A single Python file ([app/workload.py](terraform/app/workload.py), standard library only, installed by cloud-init) runs on every VM with a different role:

* **hub**: `/hub/info` reads the banner from the hub Key Vault and lists the boot-diagnostics containers in the hub Storage account.
* **app**: serves the web page and `/app/info`. It reads a secret from the app Key Vault, reads (and seeds) a blob from the app Storage account, and keeps a page-view counter there.
* **data**: `/api/products` reads a secret from the data Key Vault, reads (and seeds) a JSON product catalogue from the data Storage account, and keeps an API-call counter there.

The page shows one card per resource group. Each line is a live call made by that VM, plus the **private IP** that Key Vault and Storage resolve to, which proves the private endpoints are used.

## Terraform vs Bicep: what to point out

| Topic | Terraform | Bicep |
|---|---|---|
| Entry point | [main.tf](terraform/main.tf) + [locals.tf](terraform/locals.tf) | [main.bicep](bicep/main.bicep) (`targetScope = 'subscription'`) |
| Reuse | `modules/zone` (one folder, one file per concern) | `modules/zone.bicep` composing small modules, plus **user-defined types** ([types.bicep](bicep/modules/types.bicep)) |
| State | `terraform.tfstate` (local here; use a remote backend for teams) | No state file: Azure is the source of truth. A **Deployment Stack** tracks what it manages |
| Preview | `terraform plan` (`deploy.ps1 -Preview`) | `az deployment sub what-if` (`deploy.ps1 -Preview`) |
| Tear down | `terraform destroy` | `az stack sub delete --action-on-unmanage deleteAll` |
| Unique names | `random_string`, remembered in state | `uniqueString(subscription, prefix, location)`, deterministic |
| SSH key | Generated by the `tls` provider; private key stored in the hub Key Vault | Generated locally by `deploy.ps1` (Bicep cannot create keys) |
| Key Vault secrets | Written through the **data plane**: the deployer gets `Key Vault Secrets Officer` and a `time_sleep` waits for RBAC to apply | Written through **ARM (control plane)**: no extra role needed |
| cloud-init templating | `templatefile()` with `${var}` | `loadTextContent()` + a user-defined `func` using `reduce()`/`replace()` on `__TOKEN__` placeholders |
| Changing cloud-init later | Plan shows the VM will be **replaced** | ARM **rejects** a `customData` change on an existing VM; delete the VM first |
| Resource count | 69 (includes helper resources: random, tls, time_sleep, deployer role) | 60 |

## Prerequisites

* An Azure subscription where you can create resources and **role assignments** (Owner, or Contributor + User Access Administrator).
* Azure CLI logged in (`az login`, `az account set -s <subscription>`).
* Terraform ≥ 1.9 for [terraform/](terraform/); Azure CLI with Bicep (`az bicep install`) for [bicep/](bicep/).
* Quota for 3 B-series vCPUs per landing zone (6 if you deploy both).

## Quick start

```powershell
# Terraform
cd terraform
./deploy.ps1 -Preview      # terraform plan
./deploy.ps1               # apply, then open the demo_url output

# Bicep
cd bicep
./deploy.ps1 -Preview      # what-if
./deploy.ps1               # deployment stack, then open the demoUrl output
```

A deployment takes about 10 minutes. Give the VMs **3-5 more minutes** after it finishes: cloud-init installs nginx on the hub, and new role assignments take a moment to apply. Until then, some cards on the page show red errors. Refresh and they turn green.

## Suggested demo flow

1. **Code side by side.** Open `terraform/modules/zone` and `bicep/modules/zone.bicep`: the same building block, written in two languages.
2. **Preview.** `./deploy.ps1 -Preview` in both folders: `terraform plan` vs `what-if`.
3. **Deploy both** and open the two demo URLs (purple = Terraform, blue = Bicep).
4. **Walk the page.** Browser → hub nginx → spoke VM → managed identity → private endpoint (private IP shown) → Key Vault / Storage.
5. **Change data, not code.** In the portal, open the app Storage account → `content/site/announcement.txt`, edit it and refresh the page.
6. **Change code.** Edit the `welcome-message` text in `main.tf` / `main.bicep`, preview, apply, and refresh (the VM caches secrets for 60 s).
7. **Prove the isolation.** The spoke VMs have no public IP and no internet egress. Try opening `http://<hub-ip>:8080`: nothing answers, because only port 80 on the hub is exposed.
8. **Drift.** Delete an NSG rule in the portal, then run `terraform plan` (it detects the drift) and redeploy the Bicep stack (it restores the rule).
9. **Tear down** with `./destroy.ps1` in both folders.

## Cost and clean-up

Rough estimate, about **US$2-3 per day per landing zone**: 3 × B1s VMs, 6 private endpoints (the largest item), 1 public IP, small disks, and Key Vault/Storage usage in cents. Check current prices with the Azure pricing calculator for your region.

Always run `./destroy.ps1` after the demo. Both scripts purge the soft-deleted Key Vaults, so the next deployment can reuse the names.

## From demo to production

This is a teaching landing zone. On the way to production you would add:

* **Azure Firewall or an NVA in the hub**, with route tables on the spokes. This replaces nginx-as-gateway and allows controlled egress and spoke-to-spoke traffic.
* **Azure Bastion** instead of SSH to a public IP.
* `publicNetworkAccess = Disabled` on Key Vault and Storage, with deployments run from a self-hosted agent inside the network.
* Key Vault purge protection, shared-key access disabled on Storage, Defender for Cloud, and diagnostic settings to a Log Analytics workspace.
* Management groups and Azure Policy (see the Azure Landing Zones / AVM accelerators), plus remote Terraform state and CI/CD pipelines.
