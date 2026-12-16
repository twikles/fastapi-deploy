locals {
  ssh_user = "root" # utilisateur par défaut des images Hetzner

  hosts = {
    for name, s in local.servers : name => {
      role       = s.role
      public_ip  = hcloud_server.this[name].ipv4_address
      private_ip = s.private_ip
    }
  }

  entrypoint = var.architecture == "lb" ? "lb" : "vm-1"
}

output "ansible_inventory" {
  description = "Inventaire Ansible généré."
  value = templatefile("${path.module}/../templates/inventory.tftpl", {
    hosts        = local.hosts
    ssh_user     = local.ssh_user
    architecture = var.architecture
    extra_vars   = {}
  })
}

output "entrypoint_ip" {
  description = "IP publique du point d'entrée HTTP."
  value       = local.hosts[local.entrypoint].public_ip
}

output "ssh_user" {
  value = local.ssh_user
}

output "servers" {
  value = local.hosts
}
