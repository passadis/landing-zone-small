resource "azurerm_key_vault" "this" {
  name                       = var.names.key_vault
  resource_group_name        = var.resource_group_name
  location                   = var.location
  tenant_id                  = var.tenant_id
  sku_name                   = "standard"
  rbac_authorization_enabled = true
  soft_delete_retention_days = 7
  purge_protection_enabled   = false # demo only: lets `terraform destroy` purge the vault

  # Terraform writes secrets through the Key Vault data plane, so the deployer needs
  # network access. VMs use the private endpoint below.
  public_network_access_enabled = true
  network_acls {
    default_action = "Allow"
    bypass         = "AzureServices"
  }

  tags = var.tags
}

# The deployer needs a data-plane role to create secrets (RBAC-enabled vault).
resource "azurerm_role_assignment" "deployer_secrets_officer" {
  scope                = azurerm_key_vault.this.id
  role_definition_name = "Key Vault Secrets Officer"
  principal_id         = var.deployer_object_id
}

# New role assignments take a little while to become effective.
resource "time_sleep" "rbac_propagation" {
  depends_on      = [azurerm_role_assignment.deployer_secrets_officer]
  create_duration = "90s"
}

resource "azurerm_key_vault_secret" "this" {
  for_each = toset(nonsensitive(keys(var.secrets)))

  name         = each.key
  value        = var.secrets[each.key]
  key_vault_id = azurerm_key_vault.this.id

  depends_on = [time_sleep.rbac_propagation]
}

resource "azurerm_private_endpoint" "key_vault" {
  name                          = "pe-${var.names.key_vault}"
  resource_group_name           = var.resource_group_name
  location                      = var.location
  subnet_id                     = azurerm_subnet.endpoints.id
  custom_network_interface_name = "nic-pe-${var.names.key_vault}"
  tags                          = var.tags

  private_service_connection {
    name                           = "psc-${var.names.key_vault}"
    private_connection_resource_id = azurerm_key_vault.this.id
    subresource_names              = ["vault"]
    is_manual_connection           = false
  }

  private_dns_zone_group {
    name                 = "default"
    private_dns_zone_ids = [var.private_dns_zone_ids.key_vault]
  }
}
