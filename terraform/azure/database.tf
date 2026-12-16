# Niveau 3 : base PostgreSQL managée par Azure, commune aux deux VM applicatives.
# Azure gère l'installation, les sauvegardes et les mises à jour de PostgreSQL.
# Accès : uniquement depuis les IP publiques des VM applicatives (règles de pare-feu),
# connexion chiffrée (TLS) obligatoire.

locals {
  managed_db      = var.architecture == "lb"
  db_location     = var.db_location != "" ? var.db_location : data.azurerm_resource_group.this.location
  managed_db_user = "fastapiadmin"
  managed_db_name = "appdb"
  app_servers     = { for name, s in local.servers : name => s if s.role == "app" }
}

resource "azurerm_postgresql_flexible_server" "this" {
  count = local.managed_db ? 1 : 0

  # Le nom doit être unique dans tout Azure : suffixe dérivé du groupe et de la région
  # (Azure réserve un nom à sa région, même après un échec de création).
  name                = "${var.project}-pg-${substr(md5("${data.azurerm_resource_group.this.id}/${local.db_location}"), 0, 6)}"
  resource_group_name = data.azurerm_resource_group.this.name
  location            = local.db_location

  version    = "16"
  sku_name   = var.managed_db_sku
  storage_mb = 32768

  administrator_login    = local.managed_db_user
  administrator_password = var.db_password

  backup_retention_days         = 7
  public_network_access_enabled = true

  lifecycle {
    # Azure choisit la zone de disponibilité : ne pas recréer la base pour ça.
    ignore_changes = [zone]

    precondition {
      condition     = length(var.db_password) >= 16
      error_message = "db_password (16 caractères minimum) est requis pour la base managée : lancez via ansible-playbook deploy.yml."
    }
  }
}

resource "azurerm_postgresql_flexible_server_database" "this" {
  count = local.managed_db ? 1 : 0

  name      = local.managed_db_name
  server_id = azurerm_postgresql_flexible_server.this[0].id
  charset   = "UTF8"
  collation = "en_US.utf8"
}

# Seules les VM applicatives peuvent joindre la base.
resource "azurerm_postgresql_flexible_server_firewall_rule" "apps" {
  for_each = local.managed_db ? local.app_servers : {}

  name             = "allow-${each.key}"
  server_id        = azurerm_postgresql_flexible_server.this[0].id
  start_ip_address = azurerm_public_ip.this[each.key].ip_address
  end_ip_address   = azurerm_public_ip.this[each.key].ip_address
}
