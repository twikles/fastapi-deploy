# --- Variables communes à tous les fournisseurs (contrat) ---

variable "project" {
  description = "Préfixe des noms de ressources."
  type        = string
  default     = "fastapi-demo"

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{1,30}$", var.project))
    error_message = "project : minuscules, chiffres et tirets, 2 à 31 caractères."
  }
}

variable "architecture" {
  description = "single = 1 VM (app + base) ; lb = 1 load balancer + 2 VM app + 1 VM base."
  type        = string
  default     = "single"

  validation {
    condition     = contains(["single", "lb"], var.architecture)
    error_message = "architecture doit valoir \"single\" ou \"lb\"."
  }
}

variable "ssh_public_key_path" {
  description = "Chemin de la clé publique SSH installée sur les VM."
  type        = string
}

variable "ssh_allowed_cidrs" {
  description = "Plages d'adresses autorisées en SSH (idéalement : votre IP en /32)."
  type        = list(string)
  default     = ["0.0.0.0/0"]
}

# --- Variables propres à Azure ---

variable "location" {
  description = "Région Azure. Les abonnements étudiants n'autorisent souvent que quelques régions."
  type        = string
  default     = "swedencentral" # régions autorisées varient : voir README
}

variable "db_location" {
  description = "Région de la base managée (niveau 3). Vide = même région que les VM. Utile quand Azure manque de capacité PostgreSQL dans la région des VM."
  type        = string
  default     = ""
}

variable "vm_size" {
  description = "Taille de VM (az vm list-skus --location <région> --resource-type virtualMachines)."
  type        = string
  default     = "Standard_B2ts_v2"
}

variable "db_password" {
  description = "Mot de passe de la base managée (niveau 3). Fourni par deploy.yml, jamais écrit dans un fichier versionné."
  type        = string
  sensitive   = true
  default     = ""
}

variable "managed_db_sku" {
  description = "Taille de la base PostgreSQL managée (niveau 3)."
  type        = string
  default     = "B_Standard_B1ms"
}
