terraform {
  required_version = ">= 1.9.0"

  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = "~> 4.0"
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.6"
    }
    time = {
      source  = "hashicorp/time"
      version = "~> 0.12"
    }
    tls = {
      source  = "hashicorp/tls"
      version = "~> 4.0"
    }
  }

  # Local state keeps the demo self-contained. For a team, store state remotely, e.g.:
  # backend "azurerm" {
  #   resource_group_name  = "rg-tfstate"
  #   storage_account_name = "sttfstate<unique>"
  #   container_name       = "tfstate"
  #   key                  = "mini-landing-zone.tfstate"
  #   use_azuread_auth     = true
  # }
}

provider "azurerm" {
  # null = use the ARM_SUBSCRIPTION_ID environment variable (deploy.ps1 sets it from `az account show`).
  subscription_id = var.subscription_id

  features {
    key_vault {
      purge_soft_delete_on_destroy    = true # demo: free the Key Vault names on destroy
      recover_soft_deleted_key_vaults = true
    }
    resource_group {
      prevent_deletion_if_contains_resources = false # boot diagnostics containers are created by Azure, not Terraform
    }
  }
}
