output "resource_group_name" {
  value = var.resource_group_name
}

output "vnet_id" {
  value = azurerm_virtual_network.this.id
}

output "vnet_name" {
  value = azurerm_virtual_network.this.name
}

output "key_vault_name" {
  value = azurerm_key_vault.this.name
}

output "storage_account_name" {
  value = azurerm_storage_account.this.name
}

output "storage_blob_endpoint" {
  value = azurerm_storage_account.this.primary_blob_endpoint
}

output "vm_private_ip" {
  value = azurerm_network_interface.this.private_ip_address
}

output "vm_principal_id" {
  value = azurerm_linux_virtual_machine.this.identity[0].principal_id
}

output "public_ip_address" {
  value = var.create_public_ip ? azurerm_public_ip.this[0].ip_address : null
}

output "public_fqdn" {
  value = var.create_public_ip ? azurerm_public_ip.this[0].fqdn : null
}
