locals {
  # Une entrée par VM. IP privées fixes pour rester stables entre deux apply.
  # Niveau 3 sur Azure : la base commune est un PostgreSQL MANAGÉ (voir database.tf)
  # et non une 4e VM : les abonnements étudiants sont limités à 6 vCPU et
  # 3 IP publiques par région, soit 3 VM.
  servers = var.architecture == "lb" ? {
    lb    = { role = "lb", public_web = true, private_ip = "10.10.1.10" }
    app-1 = { role = "app", public_web = false, private_ip = "10.10.1.11" }
    app-2 = { role = "app", public_web = false, private_ip = "10.10.1.12" }
    } : {
    vm-1 = { role = "single", public_web = true, private_ip = "10.10.1.10" }
  }

  admin_user = "azureuser"
  # Les règles NSG ne mélangent pas IPv4 et IPv6 : on ne garde que l'IPv4
  # (les VM n'ont qu'une IP publique IPv4).
  ssh_cidrs_v4 = [for c in var.ssh_allowed_cidrs : c if !strcontains(c, ":")]
}

# Groupe de ressources du projet, créé une fois par bootstrap.yml (pas par Terraform) :
# l'identité de la pipeline GitHub n'a de droits que sur ce groupe, il doit donc
# survivre à un destroy pour que la pipeline puisse tout recréer.
data "azurerm_resource_group" "this" {
  name = "${var.project}-rg"
}

resource "azurerm_virtual_network" "this" {
  name                = "${var.project}-vnet"
  resource_group_name = data.azurerm_resource_group.this.name
  location            = data.azurerm_resource_group.this.location
  address_space       = ["10.10.0.0/16"]
}

resource "azurerm_subnet" "this" {
  name                 = "${var.project}-subnet"
  resource_group_name  = data.azurerm_resource_group.this.name
  virtual_network_name = azurerm_virtual_network.this.name
  address_prefixes     = ["10.10.1.0/24"]
}

# Pare-feu des VM exposées : SSH (restreint) + HTTP.
resource "azurerm_network_security_group" "web" {
  name                = "${var.project}-web"
  resource_group_name = data.azurerm_resource_group.this.name
  location            = data.azurerm_resource_group.this.location

  security_rule {
    name                       = "ssh"
    priority                   = 100
    direction                  = "Inbound"
    access                     = "Allow"
    protocol                   = "Tcp"
    source_port_range          = "*"
    destination_port_range     = "22"
    source_address_prefixes    = local.ssh_cidrs_v4
    destination_address_prefix = "*"
  }

  security_rule {
    name                       = "http"
    priority                   = 110
    direction                  = "Inbound"
    access                     = "Allow"
    protocol                   = "Tcp"
    source_port_range          = "*"
    destination_port_range     = "80"
    source_address_prefix      = "Internet"
    destination_address_prefix = "*"
  }
}

# Pare-feu des VM internes (niveau 3) : SSH seulement depuis Internet.
# Le trafic interne au réseau virtuel est autorisé par la règle Azure par défaut
# (AllowVnetInBound) ; le filtrage fin des ports 8000 et 5432 est fait par ufw.
resource "azurerm_network_security_group" "internal" {
  name                = "${var.project}-internal"
  resource_group_name = data.azurerm_resource_group.this.name
  location            = data.azurerm_resource_group.this.location

  security_rule {
    name                       = "ssh"
    priority                   = 100
    direction                  = "Inbound"
    access                     = "Allow"
    protocol                   = "Tcp"
    source_port_range          = "*"
    destination_port_range     = "22"
    source_address_prefixes    = local.ssh_cidrs_v4
    destination_address_prefix = "*"
  }
}

resource "azurerm_public_ip" "this" {
  for_each = local.servers

  name                = "${var.project}-${each.key}-ip"
  resource_group_name = data.azurerm_resource_group.this.name
  location            = data.azurerm_resource_group.this.location
  allocation_method   = "Static"
  sku                 = "Standard"
}

resource "azurerm_network_interface" "this" {
  for_each = local.servers

  name                = "${var.project}-${each.key}-nic"
  resource_group_name = data.azurerm_resource_group.this.name
  location            = data.azurerm_resource_group.this.location

  ip_configuration {
    name                          = "primary"
    subnet_id                     = azurerm_subnet.this.id
    private_ip_address_allocation = "Static"
    private_ip_address            = each.value.private_ip
    public_ip_address_id          = azurerm_public_ip.this[each.key].id
  }
}

resource "azurerm_network_interface_security_group_association" "this" {
  for_each = local.servers

  network_interface_id = azurerm_network_interface.this[each.key].id
  network_security_group_id = (each.value.public_web
    ? azurerm_network_security_group.web.id
  : azurerm_network_security_group.internal.id)
}

resource "azurerm_linux_virtual_machine" "this" {
  for_each = local.servers

  name                  = "${var.project}-${each.key}"
  resource_group_name   = data.azurerm_resource_group.this.name
  location              = data.azurerm_resource_group.this.location
  size                  = var.vm_size
  admin_username        = local.admin_user
  network_interface_ids = [azurerm_network_interface.this[each.key].id]

  disable_password_authentication = true

  admin_ssh_key {
    username   = local.admin_user
    public_key = file(pathexpand(var.ssh_public_key_path))
  }

  os_disk {
    caching              = "ReadWrite"
    storage_account_type = "Standard_LRS"
  }

  source_image_reference {
    publisher = "Canonical"
    offer     = "ubuntu-24_04-lts"
    sku       = "server"
    version   = "latest"
  }

  tags = {
    project = var.project
    role    = each.value.role
  }
}
