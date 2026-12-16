terraform {
  required_version = ">= 1.5.0"

  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = ">= 4.0, < 5.0"
    }
  }

  # Backend distant optionnel (travail en équipe / CI) :
  # backend "azurerm" { ... }
}

# Authentification : session `az login` (Azure CLI).
# L'abonnement est lu dans ARM_SUBSCRIPTION_ID (renseigné par deploy.yml).
provider "azurerm" {
  features {
    # Le groupe de ressources est dédié au projet : destroy.yml le supprime entièrement,
    # même si Azure y a laissé un objet orphelin (ex. disque système).
    resource_group {
      prevent_deletion_if_contains_resources = false
    }
    virtual_machine {
      delete_os_disk_on_deletion = true
    }
  }
}
