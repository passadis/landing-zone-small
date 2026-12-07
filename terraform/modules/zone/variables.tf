variable "zone" {
  description = "Zone key: hub, app or data."
  type        = string
}

variable "resource_group_name" {
  type = string
}

variable "location" {
  type = string
}

variable "tags" {
  type    = map(string)
  default = {}
}

variable "names" {
  description = "Resource names, computed by the root module's naming convention."
  type = object({
    resource_group  = string
    vnet            = string
    nsg             = string
    vm              = string
    key_vault       = string
    storage_account = string
  })
}

# ------------------------------------------------------------------ network
variable "address_space" {
  type = string
}

variable "workload_subnet_prefix" {
  type = string
}

variable "endpoint_subnet_prefix" {
  type = string
}

variable "nsg_rules" {
  description = "Inbound NSG rules for the workload subnet."
  type = list(object({
    name     = string
    priority = number
    access   = string
    protocol = string
    source   = string
    port     = string
  }))
}

variable "private_dns_zone_ids" {
  description = "Private DNS zones (in the hub) that the private endpoints register in."
  type = object({
    key_vault = string
    blob      = string
  })
}

# ------------------------------------------------------------------ compute
variable "vm_size" {
  type = string
}

variable "vm_private_ip" {
  type = string
}

variable "admin_username" {
  type = string
}

variable "ssh_public_key" {
  type = string
}

variable "custom_data" {
  description = "Rendered cloud-init document."
  type        = string
}

variable "create_public_ip" {
  type    = bool
  default = false
}

variable "public_ip_dns_label" {
  type    = string
  default = null
}

variable "boot_diagnostics_storage_uri" {
  description = "Blob endpoint for boot diagnostics. null = this zone's own storage account."
  type        = string
  default     = null
}

# ------------------------------------------------------------------ key vault / storage
variable "tenant_id" {
  type = string
}

variable "deployer_object_id" {
  description = "Object ID running Terraform; gets 'Key Vault Secrets Officer' to write the secrets."
  type        = string
}

variable "secrets" {
  description = "Secrets to create in this zone's Key Vault."
  type        = map(string)
  default     = {}
  sensitive   = true
}

variable "storage_containers" {
  type    = list(string)
  default = []
}
