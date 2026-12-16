# Écrit par bootstrap.yml : emplacement de l'état Terraform partagé (aucun secret).
resource_group_name  = "fastapi-demo-tfstate-rg"
storage_account_name = "fastapidemotf81958278"
container_name       = "tfstate"
key                  = "fastapi-demo.tfstate"
use_azuread_auth     = true
