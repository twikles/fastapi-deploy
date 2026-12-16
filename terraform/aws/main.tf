locals {
  servers = var.architecture == "lb" ? {
    lb    = { role = "lb", public_web = true }
    app-1 = { role = "app", public_web = false }
    app-2 = { role = "app", public_web = false }
    db    = { role = "db", public_web = false }
    } : {
    vm-1 = { role = "single", public_web = true }
  }

  ssh_cidrs_v4 = [for c in var.ssh_allowed_cidrs : c if !strcontains(c, ":")]
  ssh_cidrs_v6 = [for c in var.ssh_allowed_cidrs : c if strcontains(c, ":")]
}

# On utilise le VPC par défaut du compte pour rester simple.
data "aws_vpc" "default" {
  default = true
}

data "aws_subnets" "default" {
  filter {
    name   = "vpc-id"
    values = [data.aws_vpc.default.id]
  }

  filter {
    name   = "default-for-az"
    values = ["true"]
  }
}

# Dernière image officielle Ubuntu 24.04 (compte Canonical).
data "aws_ami" "ubuntu" {
  most_recent = true
  owners      = ["099720109477"]

  filter {
    name   = "name"
    values = ["ubuntu/images/hvm-ssd-gp3/ubuntu-noble-24.04-amd64-server-*"]
  }

  filter {
    name   = "virtualization-type"
    values = ["hvm"]
  }
}

resource "aws_key_pair" "this" {
  key_name   = "${var.project}-key"
  public_key = file(pathexpand(var.ssh_public_key_path))
}

# SSH (restreint) + sortie libre : attaché à toutes les VM.
resource "aws_security_group" "ssh" {
  name        = "${var.project}-ssh"
  description = "SSH depuis les plages autorisees"
  vpc_id      = data.aws_vpc.default.id

  ingress {
    description      = "SSH"
    from_port        = 22
    to_port          = 22
    protocol         = "tcp"
    cidr_blocks      = local.ssh_cidrs_v4
    ipv6_cidr_blocks = local.ssh_cidrs_v6
  }

  egress {
    from_port        = 0
    to_port          = 0
    protocol         = "-1"
    cidr_blocks      = ["0.0.0.0/0"]
    ipv6_cidr_blocks = ["::/0"]
  }
}

# HTTP public : uniquement la VM unique ou le load balancer.
resource "aws_security_group" "web" {
  name        = "${var.project}-web"
  description = "HTTP public"
  vpc_id      = data.aws_vpc.default.id

  ingress {
    description      = "HTTP"
    from_port        = 80
    to_port          = 80
    protocol         = "tcp"
    cidr_blocks      = ["0.0.0.0/0"]
    ipv6_cidr_blocks = ["::/0"]
  }
}

# Trafic interne entre les VM du projet (LB -> app, app -> base).
# Le filtrage fin (ports 8000 et 5432) est fait par ufw sur chaque VM.
resource "aws_security_group" "internal" {
  name        = "${var.project}-internal"
  description = "Trafic entre les VM du projet"
  vpc_id      = data.aws_vpc.default.id

  ingress {
    description = "Membres du meme groupe"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    self        = true
  }
}

resource "aws_instance" "this" {
  for_each = local.servers

  ami                         = data.aws_ami.ubuntu.id
  instance_type               = var.instance_type
  key_name                    = aws_key_pair.this.key_name
  subnet_id                   = sort(data.aws_subnets.default.ids)[0]
  associate_public_ip_address = true

  vpc_security_group_ids = concat(
    [aws_security_group.ssh.id, aws_security_group.internal.id],
    each.value.public_web ? [aws_security_group.web.id] : []
  )

  root_block_device {
    volume_size = 10
    volume_type = "gp3"
    encrypted   = true
  }

  metadata_options {
    http_tokens = "required" # IMDSv2
  }

  tags = {
    Name = "${var.project}-${each.key}"
    Role = each.value.role
  }

  lifecycle {
    # Une nouvelle AMI Ubuntu ne doit pas recréer les VM à chaque apply.
    ignore_changes = [ami]
  }
}
