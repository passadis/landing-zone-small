variable "subscription_id" {
  description = "Target subscription. Leave null to use ARM_SUBSCRIPTION_ID."
  type        = string
  default     = null
}

variable "location" {
  description = "Azure region for every resource."
  type        = string
  default     = "westeurope"
}

variable "name_prefix" {
  description = "Short prefix used in every resource name (3-8 lowercase letters/digits)."
  type        = string
  default     = "lztf"

  validation {
    condition     = can(regex("^[a-z0-9]{3,8}$", var.name_prefix))
    error_message = "name_prefix must be 3-8 lowercase letters or digits (it is used in Storage account names)."
  }
}

variable "vm_size" {
  description = "Size of the three VMs. B1s keeps the demo cheap (3 vCPUs in total)."
  type        = string
  default     = "Standard_B1s"
}

variable "admin_username" {
  description = "Linux admin user on every VM (SSH key authentication only)."
  type        = string
  default     = "azureuser"
}

variable "admin_ssh_source_cidr" {
  description = "Optional CIDR (for example your public IP + /32) allowed to SSH to the hub VM. null = no SSH from the internet."
  type        = string
  default     = null
}

variable "tags" {
  description = "Extra tags merged into the default tags."
  type        = map(string)
  default     = {}
}
