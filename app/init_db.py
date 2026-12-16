"""Crée les tables manquantes. Usage : python -m app.init_db

Idempotent : n'affiche CREATED que si au moins une table a été créée
(Ansible s'en sert pour savoir si la tâche a changé quelque chose).
"""

from sqlalchemy import inspect

from app import models  # noqa: F401  (enregistre les tables dans Base.metadata)
from app.database import Base, engine


def init_db() -> list[str]:
    existing = set(inspect(engine).get_table_names())
    missing = [name for name in Base.metadata.tables if name not in existing]
    Base.metadata.create_all(engine)
    return missing


if __name__ == "__main__":
    created = init_db()
    print(f"CREATED {', '.join(created)}" if created else "Tables déjà à jour")
