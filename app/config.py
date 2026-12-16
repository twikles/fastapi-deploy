"""Configuration de l'application, lue depuis les variables d'environnement."""

import os
import socket

# Par défaut : SQLite local, pour lancer l'app sans PostgreSQL pendant le développement.
# Sur les VM, Ansible écrit DATABASE_URL dans /etc/fastapi-app.env.
DATABASE_URL = os.getenv("DATABASE_URL", "sqlite:///./local.db")

# Créer les tables au démarrage : pratique en local, désactivé sur les VM
# (Ansible lance `python -m app.init_db` une seule fois, pour éviter une course
# entre plusieurs workers ou plusieurs VM).
AUTO_CREATE_TABLES = os.getenv("AUTO_CREATE_TABLES", "true").lower() == "true"

APP_VERSION = os.getenv("APP_VERSION", "1.0.0")

# Nom de la machine qui répond : permet de voir la répartition de charge au niveau 3.
INSTANCE_NAME = os.getenv("INSTANCE_NAME", socket.gethostname())
