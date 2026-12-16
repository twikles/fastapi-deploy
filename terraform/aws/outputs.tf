locals {
  ssh_user = "ubuntu" # utilisateur par défaut des AMI Ubuntu

  hosts = {
    for name, s in local.servers : name => {
      role       = s.role
      public_ip  = aws_instance.this[name].public_ip
      private_ip = aws_instance.this[name].private_ip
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
