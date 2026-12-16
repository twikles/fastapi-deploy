terraform {
  required_version = ">= 1.5.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = ">= 5.0, < 7.0"
    }
  }

  # Backend distant optionnel (travail en équipe / CI) :
  # backend "s3" { bucket = "...", key = "fastapi-demo/terraform.tfstate", region = "eu-west-3" }
}

# Identifiants lus depuis l'environnement standard AWS
# (AWS_PROFILE, ou AWS_ACCESS_KEY_ID / AWS_SECRET_ACCESS_KEY, ou ~/.aws/credentials).
provider "aws" {
  region = var.region

  default_tags {
    tags = {
      Project   = var.project
      ManagedBy = "terraform"
    }
  }
}
