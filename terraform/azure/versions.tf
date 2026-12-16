terraform {
  required_version = ">= 1.5.0"

  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = ">= 4.0, < 5.0"
    }
  }

  # État partagé dans un compte de stockage Azure (créé par bootstrap.yml) : le PC et
  # la pipeline GitHub voient la même infrastructure, avec verrou contre deux
  # exécutions simultanées. Paramètres : backend.hcl (écrit par bootstrap.yml).
  backend "azurerm" {}
}

# Authentification : session `az login` en local, OIDC (sans secret) dans GitHub Actions.
# L'abonnement est lu dans ARM_SUBSCRIPTION_ID (renseigné par deploy.yml).
provider "azurerm" {
  # Les fournisseurs de ressources Azure sont déjà enregistrés sur l'abonnement :
  # on saute cette étape, qui demanderait des droits sur tout l'abonnement.
  resource_provider_registrations = "none"

  features {
    virtual_machine {
      delete_os_disk_on_deletion = true
    }
  }
}
