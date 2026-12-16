locals {
  # Une entrée par VM. Les IP privées sont fixées pour rester stables entre deux apply.
  servers = var.architecture == "lb" ? {
    lb    = { role = "lb", public_web = true, private_ip = "10.10.1.10" }
    app-1 = { role = "app", public_web = false, private_ip = "10.10.1.11" }
    app-2 = { role = "app", public_web = false, private_ip = "10.10.1.12" }
    db    = { role = "db", public_web = false, private_ip = "10.10.1.20" }
    } : {
    vm-1 = { role = "single", public_web = true, private_ip = "10.10.1.10" }
  }
}

resource "hcloud_ssh_key" "this" {
  name       = "${var.project}-key"
  public_key = file(pathexpand(var.ssh_public_key_path))
}

# Réseau privé : trafic LB -> app et app -> base (non exposé sur Internet).
resource "hcloud_network" "this" {
  name     = "${var.project}-net"
  ip_range = "10.10.0.0/16"
}

resource "hcloud_network_subnet" "this" {
  network_id   = hcloud_network.this.id
  type         = "cloud"
  network_zone = var.network_zone
  ip_range     = "10.10.1.0/24"
}

# Pare-feu des VM exposées au public : SSH (restreint) + HTTP.
resource "hcloud_firewall" "web" {
  name = "${var.project}-web"

  rule {
    direction  = "in"
    protocol   = "tcp"
    port       = "22"
    source_ips = var.ssh_allowed_cidrs
  }

  rule {
    direction  = "in"
    protocol   = "tcp"
    port       = "80"
    source_ips = ["0.0.0.0/0", "::/0"]
  }

  rule {
    direction  = "in"
    protocol   = "icmp"
    source_ips = ["0.0.0.0/0", "::/0"]
  }
}

# Pare-feu des VM internes (app et base au niveau 3) : SSH seulement.
# Les pare-feu Hetzner ne filtrent que l'interface publique ; le réseau privé
# est filtré sur chaque VM par ufw (rôles Ansible).
resource "hcloud_firewall" "internal" {
  name = "${var.project}-internal"

  rule {
    direction  = "in"
    protocol   = "tcp"
    port       = "22"
    source_ips = var.ssh_allowed_cidrs
  }

  rule {
    direction  = "in"
    protocol   = "icmp"
    source_ips = ["0.0.0.0/0", "::/0"]
  }
}

resource "hcloud_server" "this" {
  for_each = local.servers

  name         = "${var.project}-${each.key}"
  server_type  = var.server_type
  image        = var.image
  location     = var.location
  ssh_keys     = [hcloud_ssh_key.this.id]
  firewall_ids = [each.value.public_web ? hcloud_firewall.web.id : hcloud_firewall.internal.id]

  labels = {
    project = var.project
    role    = each.value.role
  }

  public_net {
    ipv4_enabled = true
    ipv6_enabled = true
  }

  network {
    network_id = hcloud_network.this.id
    ip         = each.value.private_ip
  }

  depends_on = [hcloud_network_subnet.this]
}
