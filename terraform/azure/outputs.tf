locals {
  hosts = {
    for name, s in local.servers : name => {
      role       = s.role
      public_ip  = azurerm_public_ip.this[name].ip_address
      private_ip = s.private_ip
    }
  }

  entrypoint = var.architecture == "lb" ? "lb" : "vm-1"

  # Variables supplémentaires pour Ansible quand la base est managée.
  extra_vars = local.managed_db ? {
    managed_db_host = azurerm_postgresql_flexible_server.this[0].fqdn
    managed_db_user = local.managed_db_user
  } : {}
}

output "ansible_inventory" {
  description = "Inventaire Ansible généré."
  value = templatefile("${path.module}/../templates/inventory.tftpl", {
    hosts        = local.hosts
    ssh_user     = local.admin_user
    architecture = var.architecture
    extra_vars   = local.extra_vars
  })
  # Attendre que les VM, la base et ses règles d'accès existent avant Ansible.
  depends_on = [
    azurerm_linux_virtual_machine.this,
    azurerm_postgresql_flexible_server_database.this,
    azurerm_postgresql_flexible_server_firewall_rule.apps,
  ]
}

output "entrypoint_ip" {
  description = "IP publique du point d'entrée HTTP."
  value       = local.hosts[local.entrypoint].public_ip
}

output "ssh_user" {
  value = local.admin_user
}

output "servers" {
  value = local.hosts
}
