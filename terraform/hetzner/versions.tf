terraform {
  required_version = ">= 1.5.0"

  required_providers {
    hcloud = {
      source  = "hetznercloud/hcloud"
      version = ">= 1.45, < 2.0"
    }
  }

  # Backend distant optionnel (travail en équipe / CI). Exemple S3 compatible :
  # backend "s3" { ... }
}

# Le jeton est lu dans la variable d'environnement HCLOUD_TOKEN :
# il n'apparaît jamais dans les fichiers du dépôt.
provider "hcloud" {}
