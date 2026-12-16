# Déploiement automatisé d'une application FastAPI + PostgreSQL

Projet pédagogique : une petite API de notes (FastAPI + PostgreSQL) déployée sur
des VM Linux avec **Terraform** (création des VM) et **Ansible** (configuration),
le tout lancé par **une seule commande** :

```bash
ansible-playbook deploy.yml
```

Ansible orchestre tout : il demande à Terraform de créer l'infrastructure (module
`community.general.terraform`), génère l'inventaire à partir des sorties Terraform,
configure les serveurs, puis vérifie que l'API répond.

Guide pour présenter le projet à l'oral : [DEMO.md](DEMO.md).

| Niveau | Contenu | Comment |
|--------|---------|---------|
| 0 | App FastAPI + PostgreSQL sur une VM | `provider: existing` |
| 1 | Mise à jour automatisée et idempotente | Ansible (`ansible/site.yml` + rôles) |
| 2 | Création de la VM + déploiement en une commande | `deploy.yml` (Terraform + Ansible) / `destroy.yml` |
| 3 | 1 load balancer + 2 VM app + 1 base commune | `architecture: lb` (payant) |
| 4 | CI/CD | GitHub Actions (`.github/workflows/ci.yml`) |

---

## Architecture

**Niveaux 0 à 2 (`architecture: single`)** : une seule VM Ubuntu 24.04.

```
Internet ──:80──► nginx ──► uvicorn/FastAPI (127.0.0.1:8000) ──► PostgreSQL (localhost:5432)
          ──:22──► SSH (plages ssh_allowed_cidrs, clé uniquement)
```

Seuls les ports **22** (SSH) et **80** (HTTP) sont ouverts, à la fois dans le pare-feu
du fournisseur (Terraform) et sur la VM (ufw). FastAPI et PostgreSQL n'écoutent qu'en local.

**Niveau 3 (`architecture: lb`)** : un load balancer devant deux VM applicatives qui
partagent la même base.

```
                        ┌──► app-1 :8000 ──┐
Internet ──:80──► lb (HAProxy)             ├──► base PostgreSQL commune
                        └──► app-2 :8000 ──┘
```

- **Azure** : base **managée** (Azure Database for PostgreSQL Flexible Server, TLS
  obligatoire, accès limité aux IP des deux VM app). Le sujet l'autorise (« une VM ou
  une base managée ») et cela tient dans les quotas d'Azure for Students (6 vCPU,
  3 IP publiques par région) : 3 VM + 1 base managée.
- **Hetzner / AWS** : base sur une 4e VM (`db`), accessible seulement depuis les VM app
  (ufw + `pg_hba.conf`).
- HAProxy répartit le trafic en *round robin* et interroge `GET /health` sur chaque VM
  toutes les 5 s (retrait après 3 échecs, retour après 2 succès).
- Le port 8000 des VM app n'accepte que le load balancer. Seul le LB est exposé en HTTP.
- Ansible met à jour les VM app **une par une** (`serial: 1`) : l'autre continue de servir.
- Simplification assumée : les VM internes gardent une IP publique pour qu'Ansible
  s'y connecte en SSH (en production, on passerait par un bastion).

**Choix techniques**

- **Un seul outil d'orchestration : Ansible.** Terraform crée les machines (ce qu'il fait
  le mieux), Ansible le pilote puis configure les machines. Pas de script shell à maintenir.
- Pas de Docker sur les VM : venv Python + service systemd, plus simple à comprendre.
  Docker reste une **option** pour le développement local (`docker-compose.yml`).
- Terraform reste générique : un dossier par fournisseur (`terraform/azure`,
  `terraform/hetzner`, `terraform/aws`) qui expose **les mêmes sorties** ; `deploy.yml`
  ne dépend que de ce contrat (voir [terraform/README.md](terraform/README.md)).

## Arborescence

```
deploy.yml             Déploiement complet : LA commande unique
destroy.yml            Destruction de l'infrastructure (avec confirmation)
config.example.yml     Exemple de configuration (sans secret) à copier en config.yml
ansible.cfg            Configuration Ansible (lancer les commandes depuis la racine)
ansible/site.yml       Configuration des serveurs (importé par deploy.yml)
ansible/roles/         Rôles common, postgresql, app, nginx, haproxy
ansible/tasks/         Tâches communes à deploy.yml et destroy.yml (config, secrets)
ansible/inventory/     Inventaire généré + variables communes (group_vars)
terraform/azure/       VM (et base managée au niveau 3) sur Microsoft Azure
terraform/hetzner/     VM sur Hetzner Cloud
terraform/aws/         VM sur AWS EC2
terraform/templates/   Gabarit d'inventaire Ansible commun
app/                   Application FastAPI (main.py, modèles, init_db.py)
tests/                 Tests pytest (SQLite par défaut, PostgreSQL en CI)
docker-compose.yml     Option : environnement local app + PostgreSQL
.github/workflows/     Pipeline CI/CD
```

---

## Prérequis

Sur la machine qui lance le déploiement (Linux, macOS ou **WSL sous Windows**) :

| Outil | Pour | Installation |
|-------|------|--------------|
| Ansible (ansible-core ≥ 2.16) | tous les niveaux | `pipx install --include-deps ansible` |
| Collections Ansible | tous les niveaux | `ansible-galaxy collection install -r ansible/requirements.yml` (une fois) |
| Terraform ≥ 1.5 | niveaux 2-3 | https://developer.hashicorp.com/terraform/install |
| Une clé SSH | tous les niveaux | `ssh-keygen -t ed25519` |
| Un compte cloud | niveaux 2-3 | Azure (Azure for Students convient), Hetzner Cloud **ou** AWS |
| Azure CLI (`az`) | Azure uniquement | https://learn.microsoft.com/cli/azure/install-azure-cli-linux |

> **Windows** : Ansible ne fonctionne pas nativement sous Windows. Utilisez WSL
> (`wsl --install -d Ubuntu`) et clonez le projet **dans le système de fichiers Linux**
> (`~/projets/...`), pas sous `/mnt/c/` : un dossier modifiable par tous fait ignorer
> `ansible.cfg` par Ansible (sécurité), et la clé SSH doit avoir des droits stricts.

La VM cible doit être en **Ubuntu 24.04 LTS**.

---

## Configuration

```bash
cp config.example.yml config.yml
```

Éditez `config.yml` (ignoré par Git) :

| Clé | Valeurs | Défaut |
|-----|---------|--------|
| `provider` | `azure`, `hetzner`, `aws`, `existing` | — (obligatoire) |
| `architecture` | `single`, `lb` | `single` |
| `project` | préfixe des ressources | `fastapi-demo` |
| `ssh_key_path` | clé privée (la `.pub` doit être à côté) | `~/.ssh/id_ed25519` |
| `ssh_allowed_cidrs` | liste des IP autorisées en SSH | `[0.0.0.0/0, ::/0]` |
| `terraform_vars` | variables Terraform du fournisseur (région, taille…) | `{}` |
| `auto_approve` | applique le plan Terraform sans question | `false` |
| `vm_host`, `vm_user` | VM existante (`provider: existing`) | —, `ubuntu` |

Toute clé peut être remplacée en ligne de commande, sans modifier le fichier :
`ansible-playbook deploy.yml -e architecture=lb`.

Recommandé : limitez SSH à votre IP (`curl -4 ifconfig.me`), par exemple
`198.51.100.7/32`. Gardez `0.0.0.0/0` seulement si la pipeline GitHub doit déployer
(ses adresses changent) : l'accès reste protégé par la clé SSH, sans mot de passe.

### Secrets

Aucun secret n'est stocké dans le dépôt.

| Secret | Où le mettre |
|--------|--------------|
| Session Azure | `az login --use-device-code` (connexion dans le navigateur, aucun secret à copier) |
| Jeton Hetzner | `export HCLOUD_TOKEN=...`, ou fichier `~/.config/fastapi-deploy/hcloud_token` (droits 600) |
| Identifiants AWS | `aws configure` ou `export AWS_PROFILE=...` |
| Mot de passe PostgreSQL | **généré automatiquement** au premier lancement dans `.secrets/db_password` (ignoré par Git), ou fourni via `export DB_PASSWORD=...` (≥ 16 caractères `A-Za-z0-9_-`, avec majuscule, minuscule et chiffre) |

Le mot de passe n'apparaît jamais dans les logs Ansible (`no_log`). Sur les VM, il se
trouve dans `/etc/fastapi-app.env` (lisible par root et l'utilisateur de l'application).
Conservez `.secrets/db_password` : il est réutilisé à chaque relance.

---

## Lancer le déploiement

### Niveau 0-1 : sur une VM existante

Prérequis : une VM Ubuntu 24.04 joignable en SSH par clé, avec `sudo` sans mot de passe.

```bash
# config.yml : provider: existing, vm_host: <ip>, vm_user: ubuntu
ansible-playbook deploy.yml
```

Sans Terraform. Pensez à ouvrir les ports 22 et 80 dans le pare-feu de votre fournisseur.

### Niveau 2 : création de la VM + déploiement

```bash
# Azure (compte étudiant possible)
az login --use-device-code         # config.yml : provider: azure
ansible-playbook deploy.yml

# ou Hetzner Cloud
export HCLOUD_TOKEN=...            # config.yml : provider: hetzner
ansible-playbook deploy.yml

# ou AWS
aws configure                      # config.yml : provider: aws
ansible-playbook deploy.yml
```

`deploy.yml` :

1. lit `config.yml` et vérifie la clé SSH, les identifiants et le mot de passe de la base ;
2. calcule le plan Terraform ; s'il y a des changements, il les affiche et demande `oui`
   (toute **suppression** exige de taper le nom du projet, même avec `auto_approve`) ;
3. applique le plan et écrit l'inventaire `ansible/inventory/hosts.ini` à partir des sorties Terraform ;
4. configure les serveurs (`ansible/site.yml`) ;
5. vérifie `http://<ip>/health` et affiche l'adresse de l'application.

Il s'arrête à la première erreur avec un message explicite. Il est **idempotent** :
relancé sur une infrastructure à jour, Terraform affiche « Infrastructure déjà à jour »
et Ansible termine avec `changed=0`.

### Niveau 3 : load balancing

> ⚠️ **Coût** (ordres de grandeur, à vérifier sur les grilles actuelles ; facturation à
> l'heure, détruisez après le TP) :
> - Azure : 3 VM `Standard_B2ts_v2` (≈ 7 à 10 €/mois chacune) + base managée
>   `B_Standard_B1ms` (≈ 15 €/mois), soit ≈ 40 €/mois déduits du crédit Azure for Students ;
> - Hetzner : 4 VM `cx23` ≈ 16 à 20 €/mois ;
> - AWS : 4 `t3.micro` + IPv4 publiques ≈ 50 $/mois.

Une seule infrastructure par fournisseur à la fois : passer de `single` à `lb` supprime
la VM du niveau 2. Le plus clair est de détruire d'abord :

```bash
ansible-playbook destroy.yml
# config.yml : architecture: lb
ansible-playbook deploy.yml
```

Sur Azure, si la base managée manque de capacité dans la région des VM
(`RegionalAllocationFailed`), placez-la ailleurs : `terraform_vars: {db_location: spaincentral}`.

Vérifier la répartition (l'en-tête `X-Instance` alterne entre `app-1` et `app-2`) :

```bash
for i in 1 2 3 4; do curl -s -o /dev/null -D - http://<ip-lb>/health | grep -i x-instance; done
```

Tester la tolérance aux pannes : arrêtez l'app sur une VM, le trafic bascule sur l'autre
en moins de 15 s, sans erreur côté client.

```bash
ssh azureuser@<ip-app-1> sudo systemctl stop fastapi-app    # root@ sur Hetzner, ubuntu@ sur AWS
ssh azureuser@<ip-app-1> sudo systemctl start fastapi-app
```

Statistiques HAProxy via un tunnel SSH :

```bash
ssh -L 8404:127.0.0.1:8404 azureuser@<ip-lb>     # puis ouvrir http://localhost:8404
```

Les IP de chaque VM : `terraform -chdir=terraform/<fournisseur> output servers`.

---

## Vérifier le service

```bash
curl http://<ip>/health
# {"status":"ok","database":"ok","instance":"app-1"}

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

Modifiez le code dans `app/` (ou `app_version` dans `ansible/inventory/group_vars/all.yml`), puis :

```bash
ansible-playbook deploy.yml
```

Terraform ne change rien, Ansible copie le nouveau code, met à jour les dépendances si
`requirements.txt` a changé et redémarre le service seulement si nécessaire, une VM à la fois.

Pour ne relancer que la configuration des serveurs (niveau 1, inventaire déjà généré) :

```bash
DB_PASSWORD="$(cat .secrets/db_password)" ansible-playbook ansible/site.yml
```

Ajoutez `--check --diff` pour simuler sans rien modifier.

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
  `ansible-playbook --syntax-check` et `ansible-lint` sur `deploy.yml`, `destroy.yml`, `site.yml` ;
- **deploy** : lance **le même** `ansible-playbook deploy.yml` qu'en local, en mode
  `provider=existing`, avec l'inventaire généré par Terraform.

Le job **deploy** est ignoré tant que la variable `DEPLOY_ENABLED` n'est pas à `true`.
La CI ne crée ni ne détruit jamais de ressources cloud (l'état Terraform est local) :
créez l'infrastructure une fois depuis votre poste, puis laissez la CI la mettre à jour.

Pour l'activer (GitHub > Settings > Secrets and variables > Actions) :

| Type | Nom | Valeur |
|------|-----|--------|
| Secret | `DEPLOY_INVENTORY` | contenu de `ansible/inventory/hosts.ini` (généré par `deploy.yml`) |
| Secret | `DEPLOY_ENTRYPOINT` | IP publique d'entrée (`terraform output -raw entrypoint_ip`) |
| Secret | `SSH_PRIVATE_KEY` | clé privée SSH autorisée sur les VM |
| Secret | `DB_PASSWORD` | contenu de `.secrets/db_password` |
| Variable | `DEPLOY_ENABLED` | `true` |

Avec GitHub CLI, depuis la racine du projet :

```bash
gh secret set DEPLOY_INVENTORY < ansible/inventory/hosts.ini
terraform -chdir=terraform/azure output -raw entrypoint_ip | gh secret set DEPLOY_ENTRYPOINT
gh secret set SSH_PRIVATE_KEY < ~/.ssh/id_ed25519
gh secret set DB_PASSWORD < .secrets/db_password
gh variable set DEPLOY_ENABLED --body true
```

Le job utilise l'environnement GitHub `production` : vous pouvez y ajouter une
approbation manuelle (Settings > Environments). Si SSH est restreint à votre IP, la CI
(dont les IP varient) ne pourra pas se connecter.

Pour que la CI gère aussi Terraform, il faudrait un backend d'état distant et les
identifiants cloud en secrets : volontairement hors du chemin de base.

---

## Dépannage

| Symptôme | Piste |
|----------|-------|
| `ansible-playbook: command not found` | installer Ansible (voir Prérequis) ; sous Windows, passer par WSL |
| `couldn't resolve module/action 'community.general...'` | `ansible-galaxy collection install -r ansible/requirements.yml` |
| `ignoring it as an ansible.cfg source` | dossier modifiable par tous (souvent sous `/mnt/c`) : cloner dans `~` ou `chmod -R go-w .` |
| `Aucune session Azure` | `az login --use-device-code` |
| `RequestDisallowedByPolicy` (Azure) | région interdite par l'abonnement étudiant : `az policy assignment list --query "[].parameters"`, puis `terraform_vars: {location: ...}` |
| `SkuNotAvailable` / `AllocationFailed` (Azure) | taille indisponible : `az vm list-skus --location <région> --resource-type virtualMachines -o table`, puis `terraform_vars: {vm_size: ...}` |
| `RegionalAllocationFailed` / `SKU is not supported` (base Azure) | `terraform_vars: {db_location: spaincentral}` (ou `switzerlandnorth`) |
| `server type ... not found` (Hetzner) | `hcloud server-type list`, puis `terraform_vars: {server_type: ...}` |
| `no default VPC` (AWS) | `aws ec2 create-default-vpc` |
| Ansible : `UNREACHABLE` | VM encore en démarrage (relancer) ; vérifier `ssh_allowed_cidrs` et la clé ; `ssh -i <clé> <user>@<ip>` |
| `REMOTE HOST IDENTIFICATION HAS CHANGED` | IP réattribuée à une nouvelle VM : `ssh-keygen -R <ip>` |
| `Could not get lock /var/lib/dpkg/lock` | mises à jour automatiques au premier boot : relancer `deploy.yml` |
| `/health` renvoie 503 | base injoignable : `sudo journalctl -u fastapi-app -n 50` |
| 502/503 via le LB | aucune VM app saine : page de stats HAProxy (voir niveau 3) |
| Plus de détails | `ansible-playbook deploy.yml -vv` |

Logs utiles sur une VM :

```bash
sudo journalctl -u fastapi-app -f
sudo tail -f /var/log/nginx/access.log      # architecture simple
sudo journalctl -u haproxy -f               # load balancer
sudo ufw status verbose
```

## Destruction

```bash
ansible-playbook destroy.yml
```

Le playbook affiche les ressources qui seront supprimées puis exige de **taper le nom du
projet**. Sans terminal interactif, il refuse, sauf avec
`ansible-playbook destroy.yml -e confirm_destroy=<nom-du-projet>`. Avec
`provider: existing`, il ne supprime rien (la VM ne vient pas de Terraform).

Ne supprimez pas `terraform/<fournisseur>/terraform.tfstate` avant d'avoir détruit
l'infrastructure : sans lui, Terraform ne sait plus quelles ressources supprimer.
