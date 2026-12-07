data "azurerm_client_config" "current" {}

resource "random_string" "suffix" {
  length  = 5
  upper   = false
  special = false
}

# One SSH key pair for all VMs. The private key is stored in the hub Key Vault.
resource "tls_private_key" "vm" {
  algorithm = "RSA"
  rsa_bits  = 4096
}

# =============================================================================
# Resource groups: hub (platform), app (spoke), data (spoke)
# =============================================================================
resource "azurerm_resource_group" "zone" {
  for_each = local.zones

  name     = local.names[each.key].resource_group
  location = var.location
  tags     = merge(local.tags, { zone = each.key })
}

# =============================================================================
# Shared platform service: private DNS zones live in the hub
# =============================================================================
resource "azurerm_private_dns_zone" "this" {
  for_each = local.private_dns_zones

  name                = each.value
  resource_group_name = azurerm_resource_group.zone["hub"].name
  tags                = local.tags
}

# =============================================================================
# Zones: each one = VNet + NSG + Key Vault + Storage + VM (+ private endpoints, RBAC)
# =============================================================================
module "hub" {
  source = "./modules/zone"

  zone                = "hub"
  resource_group_name = azurerm_resource_group.zone["hub"].name
  location            = var.location
  tags                = azurerm_resource_group.zone["hub"].tags
  names               = local.names.hub

  address_space          = local.zones.hub.address_space
  workload_subnet_prefix = local.zones.hub.workload_subnet
  endpoint_subnet_prefix = local.zones.hub.endpoint_subnet
  nsg_rules              = local.hub_nsg_rules
  private_dns_zone_ids   = { key_vault = azurerm_private_dns_zone.this["key_vault"].id, blob = azurerm_private_dns_zone.this["blob"].id }

  vm_size             = var.vm_size
  vm_private_ip       = local.zones.hub.vm_private_ip
  admin_username      = var.admin_username
  ssh_public_key      = tls_private_key.vm.public_key_openssh
  create_public_ip    = true
  public_ip_dns_label = "${var.name_prefix}-${local.suffix}"
  custom_data = templatefile("${path.module}/cloud-init/hub.yaml.tftpl", {
    workload_b64         = local.workload_b64
    flavor               = local.flavor
    key_vault_name       = local.names.hub.key_vault
    storage_account_name = local.names.hub.storage_account
    app_ip               = local.zones.app.vm_private_ip
    data_ip              = local.zones.data.vm_private_ip
  })

  tenant_id          = data.azurerm_client_config.current.tenant_id
  deployer_object_id = data.azurerm_client_config.current.object_id
  storage_containers = local.zones.hub.containers
  secrets = {
    "platform-banner"    = "Welcome to the ${local.flavor} mini landing zone. This banner is a secret in the hub Key Vault."
    "vm-ssh-private-key" = tls_private_key.vm.private_key_openssh
  }
}

module "app" {
  source = "./modules/zone"

  zone                = "app"
  resource_group_name = azurerm_resource_group.zone["app"].name
  location            = var.location
  tags                = azurerm_resource_group.zone["app"].tags
  names               = local.names.app

  address_space          = local.zones.app.address_space
  workload_subnet_prefix = local.zones.app.workload_subnet
  endpoint_subnet_prefix = local.zones.app.endpoint_subnet
  nsg_rules              = local.spoke_nsg_rules
  private_dns_zone_ids   = { key_vault = azurerm_private_dns_zone.this["key_vault"].id, blob = azurerm_private_dns_zone.this["blob"].id }

  vm_size        = var.vm_size
  vm_private_ip  = local.zones.app.vm_private_ip
  admin_username = var.admin_username
  ssh_public_key = tls_private_key.vm.public_key_openssh
  custom_data = templatefile("${path.module}/cloud-init/workload.yaml.tftpl", {
    workload_b64         = local.workload_b64
    role                 = "app"
    flavor               = local.flavor
    key_vault_name       = local.names.app.key_vault
    storage_account_name = local.names.app.storage_account
    storage_container    = "content"
  })
  boot_diagnostics_storage_uri = module.hub.storage_blob_endpoint # platform storage collects every VM's boot logs

  tenant_id          = data.azurerm_client_config.current.tenant_id
  deployer_object_id = data.azurerm_client_config.current.object_id
  storage_containers = local.zones.app.containers
  secrets = {
    "welcome-message" = "Hello from the app spoke! The ${local.flavor} deployment stored this text in Key Vault, and the VM read it with its managed identity."
  }
}

module "data" {
  source = "./modules/zone"

  zone                = "data"
  resource_group_name = azurerm_resource_group.zone["data"].name
  location            = var.location
  tags                = azurerm_resource_group.zone["data"].tags
  names               = local.names.data

  address_space          = local.zones.data.address_space
  workload_subnet_prefix = local.zones.data.workload_subnet
  endpoint_subnet_prefix = local.zones.data.endpoint_subnet
  nsg_rules              = local.spoke_nsg_rules
  private_dns_zone_ids   = { key_vault = azurerm_private_dns_zone.this["key_vault"].id, blob = azurerm_private_dns_zone.this["blob"].id }

  vm_size        = var.vm_size
  vm_private_ip  = local.zones.data.vm_private_ip
  admin_username = var.admin_username
  ssh_public_key = tls_private_key.vm.public_key_openssh
  custom_data = templatefile("${path.module}/cloud-init/workload.yaml.tftpl", {
    workload_b64         = local.workload_b64
    role                 = "data"
    flavor               = local.flavor
    key_vault_name       = local.names.data.key_vault
    storage_account_name = local.names.data.storage_account
    storage_container    = "data"
  })
  boot_diagnostics_storage_uri = module.hub.storage_blob_endpoint

  tenant_id          = data.azurerm_client_config.current.tenant_id
  deployer_object_id = data.azurerm_client_config.current.object_id
  storage_containers = local.zones.data.containers
  secrets = {
    "dataset-name" = "Landing Zone Café menu (data spoke, ${local.flavor})"
  }
}

# =============================================================================
# Connectivity: hub <-> spoke VNet peering (no spoke-to-spoke peering)
# =============================================================================
locals {
  spokes = {
    app  = { resource_group = module.app.resource_group_name, vnet_name = module.app.vnet_name, vnet_id = module.app.vnet_id }
    data = { resource_group = module.data.resource_group_name, vnet_name = module.data.vnet_name, vnet_id = module.data.vnet_id }
  }
  vnet_ids = {
    hub  = module.hub.vnet_id
    app  = module.app.vnet_id
    data = module.data.vnet_id
  }
}

resource "azurerm_virtual_network_peering" "hub_to_spoke" {
  for_each = toset(["app", "data"])

  name                      = "peer-hub-to-${each.key}"
  resource_group_name       = module.hub.resource_group_name
  virtual_network_name      = module.hub.vnet_name
  remote_virtual_network_id = local.spokes[each.key].vnet_id
  allow_forwarded_traffic   = false
}

resource "azurerm_virtual_network_peering" "spoke_to_hub" {
  for_each = toset(["app", "data"])

  name                      = "peer-${each.key}-to-hub"
  resource_group_name       = local.spokes[each.key].resource_group
  virtual_network_name      = local.spokes[each.key].vnet_name
  remote_virtual_network_id = module.hub.vnet_id
  allow_forwarded_traffic   = false
}

# Every VNet resolves privatelink.* names through the hub's private DNS zones.
resource "azurerm_private_dns_zone_virtual_network_link" "this" {
  for_each = {
    for pair in setproduct(keys(local.private_dns_zones), keys(local.zones)) :
    "${pair[0]}-${pair[1]}" => { dns_zone = pair[0], zone = pair[1] }
  }

  name                  = "link-${local.names[each.value.zone].vnet}"
  resource_group_name   = azurerm_resource_group.zone["hub"].name
  private_dns_zone_name = azurerm_private_dns_zone.this[each.value.dns_zone].name
  virtual_network_id    = local.vnet_ids[each.value.zone]
  registration_enabled  = false
  tags                  = local.tags
}
