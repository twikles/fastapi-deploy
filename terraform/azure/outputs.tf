locals {
  hosts = {
    for name, s in local.servers : name => {
      role       = s.role
      public_ip  = azurerm_public_ip.this[name].ip_address
      private_ip = s.private_ip
    }
  }

  entrypoint = var.architecture == "lb" ? "lb" : "vm-1"
}

output "ansible_inventory" {
  description = "Inventaire Ansible généré."
  value = templatefile("${path.module}/../templates/inventory.tftpl", {
    hosts        = local.hosts
    ssh_user     = local.admin_user
    architecture = var.architecture
  })
  # Attendre que les VM existent avant que deploy.sh lance Ansible.
  depends_on = [azurerm_linux_virtual_machine.this]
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
