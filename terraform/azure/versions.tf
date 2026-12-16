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
# L'abonnement est lu dans ARM_SUBSCRIPTION_ID (renseigné par deploy.sh).
provider "azurerm" {
  features {}
}
