# Déploiement automatisé d'une application FastAPI + PostgreSQL

Projet pédagogique : une petite API de notes (FastAPI + PostgreSQL) déployée sur
une VM Linux avec **Terraform** (création des VM) et **Ansible** (configuration),
le tout lancé par **une seule commande** :

```bash
./deploy.sh
```

Guide pour présenter le projet à l'oral : [DEMO.md](DEMO.md).

Le projet progresse par niveaux, du déploiement sur une VM existante jusqu'à une
architecture avec load balancer et une pipeline CI/CD.

| Niveau | Contenu | Comment |
|--------|---------|---------|
| 0 | App FastAPI + PostgreSQL sur une VM | `PROVIDER=existing` |
| 1 | Déploiement automatisé et idempotent | Ansible (`ansible/`) |
| 2 | Création de la VM + déploiement en une commande | Terraform + `deploy.sh` / `destroy.sh` |
| 3 | 1 load balancer + 2 VM app + 1 base commune | `ARCHITECTURE=lb` (optionnel, payant) |
| 4 | CI/CD | GitHub Actions (`.github/workflows/ci.yml`) |

---

## Architecture

**Niveaux 0 à 2 (`ARCHITECTURE=single`)** : une seule VM Ubuntu 24.04.

```
Internet ──:80──► nginx ──► uvicorn/FastAPI (127.0.0.1:8000) ──► PostgreSQL (localhost:5432)
          ──:22──► SSH (plages SSH_ALLOWED_CIDRS)
```

Seuls les ports **22** (SSH) et **80** (HTTP) sont ouverts, à la fois dans le pare-feu
du fournisseur (Terraform) et sur la VM (ufw). FastAPI et PostgreSQL n'écoutent qu'en local.

**Niveau 3 (`ARCHITECTURE=lb`)** : quatre VM sur un réseau privé.

```
                        ┌──► app-1 :8000 ──┐
Internet ──:80──► lb (HAProxy)             ├──► db (PostgreSQL :5432)
                        └──► app-2 :8000 ──┘
```

- HAProxy répartit le trafic en *round robin* et interroge `GET /health` sur chaque VM
  toutes les 5 s (retrait après 3 échecs, retour après 2 succès).
- Le port 8000 des VM app n'accepte que le load balancer ; le port 5432 de la base
  n'accepte que les VM app (ufw + `pg_hba.conf`). Seul le LB est exposé en HTTP.
- Ansible met à jour les VM app **une par une** (`serial: 1`) : l'autre continue de servir.
- Simplification assumée : les VM internes gardent une IP publique pour qu'Ansible
  s'y connecte en SSH (en production, on passerait par un bastion).

**Choix techniques**

- Pas de Docker sur les VM : venv Python + service systemd, plus simple à comprendre.
  Docker reste une **option** pour le développement local (`docker-compose.yml`).
- Terraform reste générique : un dossier par fournisseur (`terraform/hetzner`, `terraform/azure`,
  `terraform/aws`) qui expose **les mêmes sorties** ; `deploy.sh` et Ansible ne dépendent
  que de ce contrat (voir [terraform/README.md](terraform/README.md)). Aucun fournisseur
  n'est imposé : choisissez-en un, ou utilisez une VM existante.

## Arborescence

```
app/                   Application FastAPI (main.py, modèles, init_db.py)
tests/                 Tests pytest (SQLite par défaut, PostgreSQL en CI)
ansible/               site.yml + rôles common, postgresql, app, nginx, haproxy
terraform/hetzner/     VM sur Hetzner Cloud
terraform/aws/         VM sur AWS EC2
terraform/azure/       VM sur Microsoft Azure
terraform/templates/   Gabarit d'inventaire Ansible commun
deploy.sh              Déploiement complet (commande unique)
destroy.sh             Destruction de l'infrastructure (avec confirmation)
scripts/lib.sh         Fonctions communes aux deux scripts
deploy.env.example     Exemple de configuration (sans secret)
docker-compose.yml     Option : environnement local app + PostgreSQL
.github/workflows/     Pipeline CI/CD
```

---

## Prérequis

Sur la machine qui lance le déploiement (Linux, macOS ou **WSL sous Windows**) :

| Outil | Pour | Installation |
|-------|------|--------------|
| bash, ssh, curl | scripts | inclus dans la plupart des systèmes |
| Ansible (ansible-core ≥ 2.15) | tous les niveaux | `pipx install --include-deps ansible` |
| Terraform ≥ 1.5 | niveaux 2-3 | https://developer.hashicorp.com/terraform/install |
| Une clé SSH | tous les niveaux | `ssh-keygen -t ed25519` |
| Un compte cloud | niveaux 2-3 | Hetzner Cloud, AWS **ou** Azure (Azure for Students convient) |
| Azure CLI (`az`) | Azure uniquement | https://learn.microsoft.com/cli/azure/install-azure-cli-linux |

> **Windows** : Ansible ne fonctionne pas nativement sous Windows. Utilisez WSL
> (`wsl --install -d Ubuntu`) et clonez le projet **dans le système de fichiers Linux**
> (`~/projets/...`), pas sous `/mnt/c/` : sinon les permissions de la clé SSH et du
> fichier `ansible.cfg` posent problème.

La VM cible doit être en **Ubuntu 24.04 LTS**.

---

## Configuration

```bash
cp deploy.env.example deploy.env
chmod +x deploy.sh destroy.sh      # une fois, si les scripts ne sont pas exécutables
```

Éditez `deploy.env` (ignoré par Git). Variables principales :

| Variable | Valeurs | Défaut |
|----------|---------|--------|
| `PROVIDER` | `existing`, `hetzner`, `aws`, `azure` | — (obligatoire) |
| `ARCHITECTURE` | `single`, `lb` | `single` |
| `PROJECT` | préfixe des ressources | `fastapi-demo` |
| `SSH_KEY_PATH` | clé privée (la `.pub` doit être à côté) | `~/.ssh/id_ed25519` |
| `SSH_ALLOWED_CIDRS` | IP autorisées en SSH, séparées par des virgules | `0.0.0.0/0,::/0` |
| `VM_HOST`, `VM_USER` | VM existante (`PROVIDER=existing`) | —, `ubuntu` |
| `AUTO_APPROVE` | applique le plan Terraform sans question | `false` |

Recommandé : limitez SSH à votre IP (`curl -4 ifconfig.me` pour la connaître),
par exemple `SSH_ALLOWED_CIDRS=198.51.100.7/32`.

Toute variable déjà définie dans l'environnement est prioritaire sur `deploy.env`.

### Secrets

Aucun secret n'est stocké dans le dépôt.

| Secret | Où le mettre |
|--------|--------------|
| Jeton Hetzner | `export HCLOUD_TOKEN=...`, ou fichier `~/.config/fastapi-deploy/hcloud_token` (droits 600) lu automatiquement (console Hetzner > projet > Security > API tokens, Read & Write) |
| Identifiants AWS | `aws configure` ou `export AWS_PROFILE=...` |
| Session Azure | `az login --use-device-code` (connexion dans le navigateur, aucun secret à copier) |
| Mot de passe PostgreSQL | **généré automatiquement** au premier lancement dans `.secrets/db_password` (ignoré par Git), ou fourni via `export DB_PASSWORD=...` (≥ 16 caractères `A-Za-z0-9_-`) |

Le mot de passe n'apparaît pas dans les logs Ansible (`no_log`). Sur la VM, il se trouve
dans `/etc/fastapi-app.env` (lisible par root et par l'utilisateur de l'application uniquement).
Conservez `.secrets/db_password` : c'est lui qui est réutilisé à chaque relance.

---

## Lancer le déploiement

### Niveau 0-1 : sur une VM existante

Prérequis : une VM Ubuntu 24.04 joignable en SSH par clé, avec `sudo` sans mot de passe.

```bash
# deploy.env : PROVIDER=existing, VM_HOST=<ip>, VM_USER=ubuntu
./deploy.sh
```

Sans Terraform. Pensez à ouvrir les ports 22 et 80 dans le pare-feu de votre fournisseur.

### Niveau 2 : création de la VM + déploiement

```bash
# Hetzner Cloud
export HCLOUD_TOKEN=...            # deploy.env : PROVIDER=hetzner
./deploy.sh

# ou AWS
aws configure                      # deploy.env : PROVIDER=aws
./deploy.sh

# ou Azure (compte étudiant possible)
az login --use-device-code         # deploy.env : PROVIDER=azure
./deploy.sh
```

Le script :

1. vérifie les outils, la configuration, la clé SSH et les identifiants ;
2. lance `terraform plan` ; s'il y a des changements, il affiche le plan et demande `oui` ;
3. écrit l'inventaire `ansible/inventory/hosts.ini` à partir des sorties Terraform ;
4. lance le playbook Ansible ;
5. vérifie `http://<ip>/health` et affiche l'URL et des exemples.

Il s'arrête à la première erreur avec un message explicite. Il est **relançable** : si
l'infrastructure existe déjà, Terraform ne crée rien (« Infrastructure déjà à jour »)
et Ansible ne modifie que ce qui a changé.

### Niveau 3 : load balancing (optionnel)

> ⚠️ **Coût** : 4 VM au lieu d'une. Ordres de grandeur (à vérifier sur les grilles
> tarifaires actuelles) : Hetzner `cx23` ≈ 4 à 5 €/mois par VM, soit ≈ 16 à 20 €/mois ;
> Azure `Standard_B2ts_v2` ≈ 7 à 10 €/mois par VM, IP publique comprise, soit ≈ 30 à 40 €/mois
> (déduits du crédit Azure for Students) ;
> AWS `t3.micro` à Paris ≈ 9 $/mois par VM + ≈ 3,6 $/mois par IPv4 publique, soit
> ≈ 50 $/mois. La facturation est horaire : détruisez l'infrastructure après le TP.

Une seule infrastructure par fournisseur à la fois : passer de `single` à `lb` **supprime
la VM du niveau 2** (et ses données). Le script le détecte et demande de taper le nom du
projet avant toute suppression. Le plus clair est de détruire d'abord :

```bash
./destroy.sh
# deploy.env : ARCHITECTURE=lb
./deploy.sh
```

Vérifier la répartition (l'en-tête `X-Instance` alterne entre `app-1` et `app-2`) :

```bash
for i in 1 2 3 4; do curl -s -o /dev/null -D - http://<ip-lb>/health | grep -i x-instance; done
```

Tester la tolérance aux pannes : arrêtez l'app sur une VM, le trafic bascule sur l'autre
en moins de 15 s.

```bash
ssh root@<ip-app-1> systemctl stop fastapi-app     # (ubuntu@ sur AWS, azureuser@ sur Azure, avec sudo)
```

Statistiques HAProxy via un tunnel SSH :

```bash
ssh -L 8404:127.0.0.1:8404 root@<ip-lb>     # puis ouvrir http://localhost:8404
```

Les IP de chaque VM : `terraform -chdir=terraform/<fournisseur> output servers`.

---

## Vérifier le service

```bash
curl http://<ip>/health
# {"status":"ok","database":"ok","instance":"vm-1"}

curl -X POST http://<ip>/notes -H 'Content-Type: application/json' \
     -d '{"title":"Bonjour","content":"Ma première note"}'
curl http://<ip>/notes
curl http://<ip>/notes/1
curl -X DELETE http://<ip>/notes/1
```

Documentation interactive : `http://<ip>/docs`.

| Route | Rôle |
|-------|------|
| `GET /` | informations (version, instance) |
| `GET /health` | santé de l'app et de la base (200 ou 503) |
| `GET /notes?limit=&offset=` | liste des notes |
| `POST /notes` | création (`title` obligatoire, `content` facultatif) |
| `GET /notes/{id}` | lecture |
| `DELETE /notes/{id}` | suppression |

## Mettre à jour l'application

Modifiez le code dans `app/`, puis :

```bash
./deploy.sh
```

Terraform ne change rien, Ansible copie le nouveau code, met à jour les dépendances si
`requirements.txt` a changé et redémarre le service seulement si nécessaire.

Pour ne relancer que la partie Ansible (inventaire déjà généré) :

```bash
DB_PASSWORD="$(cat .secrets/db_password)" ANSIBLE_CONFIG=ansible/ansible.cfg \
  ansible-playbook -i ansible/inventory/hosts.ini --private-key ~/.ssh/id_ed25519 ansible/site.yml
```

Simulation sans rien modifier : `ANSIBLE_EXTRA_ARGS="--check --diff" ./deploy.sh`.

## Développement local

Sans base de données (SQLite) :

```bash
python3 -m venv .venv && . .venv/bin/activate
pip install -r requirements-dev.txt
uvicorn app.main:app --reload       # http://127.0.0.1:8000/docs
pytest
ruff check .
```

Avec PostgreSQL, via Docker (option) :

```bash
docker compose up --build           # http://127.0.0.1:8000/health
docker compose down -v              # arrêt + suppression des données
```

---

## CI/CD (niveau 4)

Fichier : [.github/workflows/ci.yml](.github/workflows/ci.yml).

| Événement | Ce qui s'exécute |
|-----------|------------------|
| `pull_request` vers `main` | tests + vérifications |
| `push` sur `main` | tests + vérifications, puis déploiement **si activé** |
| `workflow_dispatch` (bouton *Run workflow*) | idem `push` |

Jobs :

- **test** : `ruff check` puis `pytest` contre un vrai PostgreSQL (service Docker de la CI) ;
- **infra** : `terraform fmt -check` + `terraform validate` (sans identifiants),
  `ansible-playbook --syntax-check`, `ansible-lint`, `shellcheck` ;
- **deploy** : lance `./deploy.sh` en mode `PROVIDER=existing` vers une VM déjà créée.

Le job **deploy** est ignoré tant que la variable `DEPLOY_ENABLED` n'est pas à `true`.
La CI ne crée ni ne détruit jamais de ressources cloud (l'état Terraform est local) :
créez la VM une fois depuis votre poste avec `./deploy.sh`, puis laissez la CI la mettre à jour.

Pour l'activer (GitHub > Settings > Secrets and variables > Actions) :

| Type | Nom | Valeur |
|------|-----|--------|
| Secret | `DEPLOY_HOST` | IP de la VM (`entrypoint_ip` de Terraform) |
| Secret | `DEPLOY_USER` | `root` (Hetzner), `ubuntu` (AWS) ou `azureuser` (Azure) |
| Secret | `SSH_PRIVATE_KEY` | clé privée SSH autorisée sur la VM (idéalement une clé dédiée à la CI) |
| Secret | `DB_PASSWORD` | contenu de `.secrets/db_password` |
| Variable | `DEPLOY_ENABLED` | `true` |

Le job utilise l'environnement GitHub `production` : vous pouvez y ajouter une
approbation manuelle (Settings > Environments). Si SSH est restreint à votre IP, la CI
(dont les IP varient) ne pourra pas se connecter : élargissez `SSH_ALLOWED_CIDRS` ou
utilisez un runner auto-hébergé.

Pour que la CI gère aussi Terraform, il faudrait un backend d'état distant (S3, etc.)
et les identifiants cloud en secrets : volontairement hors du chemin de base.

---

## Dépannage

| Symptôme | Piste |
|----------|-------|
| `commande 'ansible-playbook' introuvable` | installer Ansible (voir Prérequis) ; sous Windows, passer par WSL |
| `HCLOUD_TOKEN n'est pas défini` | `export HCLOUD_TOKEN=...` dans le terminal courant |
| `server type ... not found` (Hetzner) | `hcloud server-type list`, puis `TF_VAR_server_type=...` dans `deploy.env` |
| `no default VPC` (AWS) | créer un VPC par défaut : `aws ec2 create-default-vpc` |
| `RequestDisallowedByPolicy` (Azure) | région interdite par l'abonnement étudiant : voir les régions permises avec `az policy assignment list --query "[].parameters"` puis `TF_VAR_location=...` |
| `SkuNotAvailable` (Azure) | taille indisponible : lister les tailles avec `az vm list-skus --location <région> --resource-type virtualMachines -o table` puis `TF_VAR_vm_size=...` |
| Ansible : `UNREACHABLE` | VM encore en démarrage (relancer) ; vérifier `SSH_ALLOWED_CIDRS` et la clé ; `ssh -i <clé> <user>@<ip>` |
| `REMOTE HOST IDENTIFICATION HAS CHANGED` | l'IP a été réattribuée à une nouvelle VM : `ssh-keygen -R <ip>` |
| `Could not get lock /var/lib/dpkg/lock` | mises à jour automatiques au premier boot : relancer `./deploy.sh` |
| `/health` renvoie 503 | base injoignable : `sudo systemctl status postgresql` sur la VM de base |
| `/health` ne répond pas | `sudo systemctl status fastapi-app` et `sudo journalctl -u fastapi-app -n 50` |
| 502/503 via le LB | aucune VM app saine : page de stats HAProxy (voir niveau 3) |
| Plus de détails Ansible | `ANSIBLE_EXTRA_ARGS="-vv" ./deploy.sh` |

Logs utiles sur la VM :

```bash
sudo journalctl -u fastapi-app -f
sudo tail -f /var/log/nginx/access.log      # architecture simple
sudo journalctl -u haproxy -f               # load balancer
sudo ufw status verbose
```

## Destruction

```bash
./destroy.sh
```

Le script affiche les ressources qui seront supprimées puis exige de **taper le nom du
projet**. Sans terminal interactif, il refuse, sauf avec
`CONFIRM_DESTROY=<nom-du-projet> ./destroy.sh`. Avec `PROVIDER=existing`, il ne supprime
rien (la VM ne vient pas de Terraform).

Ne supprimez pas `terraform/<fournisseur>/terraform.tfstate` avant d'avoir détruit
l'infrastructure : sans lui, Terraform ne sait plus quelles ressources supprimer
(il faudrait alors les supprimer depuis la console du fournisseur).
