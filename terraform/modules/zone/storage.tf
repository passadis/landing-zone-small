resource "azurerm_storage_account" "this" {
  name                            = var.names.storage_account
  resource_group_name             = var.resource_group_name
  location                        = var.location
  account_kind                    = "StorageV2"
  account_tier                    = "Standard"
  account_replication_type        = "LRS"
  min_tls_version                 = "TLS1_2"
  https_traffic_only_enabled      = true
  allow_nested_items_to_be_public = false

  # Boot diagnostics (hub) and the azurerm provider's own reads use the public endpoint.
  # VMs use the private endpoint below and Entra ID (RBAC), never account keys.
  public_network_access_enabled = true

  tags = var.tags
}

# Containers are created through Azure Resource Manager; the VMs seed the blobs themselves.
resource "azurerm_storage_container" "this" {
  for_each = toset(var.storage_containers)

  name                  = each.value
  storage_account_id    = azurerm_storage_account.this.id
  container_access_type = "private"
}

resource "azurerm_private_endpoint" "blob" {
  name                          = "pe-${var.names.storage_account}-blob"
  resource_group_name           = var.resource_group_name
  location                      = var.location
  subnet_id                     = azurerm_subnet.endpoints.id
  custom_network_interface_name = "nic-pe-${var.names.storage_account}-blob"
  tags                          = var.tags

  private_service_connection {
    name                           = "psc-${var.names.storage_account}-blob"
    private_connection_resource_id = azurerm_storage_account.this.id
    subresource_names              = ["blob"]
    is_manual_connection           = false
  }

  private_dns_zone_group {
    name                 = "default"
    private_dns_zone_ids = [var.private_dns_zone_ids.blob]
  }
}
