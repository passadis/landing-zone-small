output "demo_url" {
  description = "Open this in a browser (allow 3-5 minutes after apply for cloud-init and RBAC)."
  value       = "http://${module.hub.public_fqdn}"
}

output "hub_public_ip" {
  value = module.hub.public_ip_address
}

output "resource_groups" {
  value = { for zone, rg in azurerm_resource_group.zone : zone => rg.name }
}

output "key_vaults" {
  value = { hub = module.hub.key_vault_name, app = module.app.key_vault_name, data = module.data.key_vault_name }
}

output "storage_accounts" {
  value = { hub = module.hub.storage_account_name, app = module.app.storage_account_name, data = module.data.storage_account_name }
}

output "vm_private_ips" {
  value = { hub = module.hub.vm_private_ip, app = module.app.vm_private_ip, data = module.data.vm_private_ip }
}

output "get_ssh_key_command" {
  description = "Download the VM SSH private key from the hub Key Vault."
  value       = "az keyvault secret show --vault-name ${module.hub.key_vault_name} --name vm-ssh-private-key --query value -o tsv > lz_tf_key"
}

output "ssh_commands" {
  description = "Needs admin_ssh_source_cidr. Spoke VMs are reached through the hub (jump host)."
  value = {
    hub  = "ssh -i lz_tf_key ${var.admin_username}@${module.hub.public_fqdn}"
    app  = "ssh -i lz_tf_key -o ProxyCommand=\"ssh -i lz_tf_key -W %h:%p ${var.admin_username}@${module.hub.public_fqdn}\" ${var.admin_username}@${module.app.vm_private_ip}"
    data = "ssh -i lz_tf_key -o ProxyCommand=\"ssh -i lz_tf_key -W %h:%p ${var.admin_username}@${module.hub.public_fqdn}\" ${var.admin_username}@${module.data.vm_private_ip}"
  }
}
