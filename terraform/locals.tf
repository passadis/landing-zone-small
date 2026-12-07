locals {
  flavor = "Terraform"
  suffix = random_string.suffix.result

  tags = merge({
    workload    = "mini-landing-zone"
    environment = "demo"
    iac         = "terraform"
  }, var.tags)

  # ---------------------------------------------------------------- address plan
  # One VNet per resource group. Each VNet has a workload subnet (the VM) and a
  # private-endpoint subnet (Key Vault + Storage).
  zones = {
    hub = {
      address_space   = "10.10.0.0/16"
      workload_subnet = "10.10.1.0/24"
      endpoint_subnet = "10.10.2.0/24"
      vm_private_ip   = "10.10.1.4"
      containers      = []
    }
    app = {
      address_space   = "10.11.0.0/16"
      workload_subnet = "10.11.1.0/24"
      endpoint_subnet = "10.11.2.0/24"
      vm_private_ip   = "10.11.1.4"
      containers      = ["content"]
    }
    data = {
      address_space   = "10.12.0.0/16"
      workload_subnet = "10.12.1.0/24"
      endpoint_subnet = "10.12.2.0/24"
      vm_private_ip   = "10.12.1.4"
      containers      = ["data"]
    }
  }

  # ---------------------------------------------------------------- naming convention
  # <type>-<prefix>-<zone>[-<suffix>]; globally unique names get a random suffix.
  names = {
    for zone in keys(local.zones) : zone => {
      resource_group  = "rg-${var.name_prefix}-${zone}"
      vnet            = "vnet-${var.name_prefix}-${zone}"
      nsg             = "nsg-${var.name_prefix}-${zone}"
      vm              = "vm-${var.name_prefix}-${zone}"
      key_vault       = "kv-${var.name_prefix}-${zone}-${local.suffix}"
      storage_account = "st${var.name_prefix}${zone}${local.suffix}"
    }
  }

  # Shared platform service in the hub: private DNS zones for the private endpoints.
  private_dns_zones = {
    key_vault = "privatelink.vaultcore.azure.net"
    blob      = "privatelink.blob.core.windows.net"
  }

  # ---------------------------------------------------------------- network security
  # Hub: the only public entry point (HTTP), plus optional admin SSH.
  hub_nsg_rules = concat(
    [{ name = "allow-http-from-internet", priority = 100, access = "Allow", protocol = "Tcp", source = "Internet", port = "80" }],
    var.admin_ssh_source_cidr == null ? [] : [
      { name = "allow-ssh-from-admin", priority = 110, access = "Allow", protocol = "Tcp", source = var.admin_ssh_source_cidr, port = "22" }
    ]
  )

  # Spokes: only the hub may talk to the VMs; spoke-to-spoke traffic is denied.
  spoke_nsg_rules = [
    { name = "allow-app-port-from-hub", priority = 100, access = "Allow", protocol = "Tcp", source = local.zones.hub.address_space, port = "8080" },
    { name = "allow-ssh-from-hub", priority = 110, access = "Allow", protocol = "Tcp", source = local.zones.hub.address_space, port = "22" },
    { name = "deny-other-vnet-inbound", priority = 4000, access = "Deny", protocol = "*", source = "VirtualNetwork", port = "*" },
  ]

  workload_b64 = filebase64("${path.module}/app/workload.py")
}
