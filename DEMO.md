# Guide de démonstration (oral, ~10-15 min)

Toutes les commandes se lancent dans **Ubuntu 24.04** (menu Démarrer), depuis le projet :

```bash
cd ~/fastapi-deploy
IP=$(terraform -chdir=terraform/azure output -raw entrypoint_ip)   # adresse de la VM
echo $IP
```

---

## Préparation (la veille et 15 min avant)

- [ ] La VM tourne : `curl http://$IP/health` répond `{"status":"ok","database":"ok",...}`.
- [ ] Si elle a été détruite : `./deploy.sh` (≈ 5 min) **la veille**, pas pendant l'oral.
- [ ] **Si tu présentes depuis un autre réseau** (école...), SSH n'est autorisé que depuis
      ton IP de la maison. Mets à jour le pare-feu depuis le nouveau réseau (≈ 1 min) :
      ```bash
      SSH_ALLOWED_CIDRS=$(curl -4 -s https://api.ipify.org)/32 ./deploy.sh
      ```
- [ ] Session Azure active : `az account show -o table` (sinon `az login --use-device-code`).
- [ ] Onglets ouverts dans le navigateur :
      `http://<IP>/docs`, le dépôt GitHub, l'onglet **Actions** du dépôt.
- [ ] Le prof a accès au dépôt (privé) : GitHub > Settings > Collaborators > Add people.
- [ ] Plan B prêt (voir en bas).

---

## Déroulé

### 1. Le problème et l'objectif (1 min)

> « Déployer une application web avec sa base de données de façon **automatisée,
> reproductible et sûre** : une seule commande crée le serveur, l'installe et vérifie
> que tout marche. »

### 2. L'architecture (2 min) — montrer le schéma du README

```
Internet ──:80──► nginx ──► FastAPI (127.0.0.1:8000) ──► PostgreSQL (localhost)
```

Les points à dire :
- **FastAPI** : l'API (créer / lire / supprimer des notes) + route `/health`.
- **Terraform** crée l'infrastructure (VM, réseau, pare-feu, IP) sur Azure.
- **Ansible** configure la VM (paquets, base, application, nginx, pare-feu).
- **deploy.sh** enchaîne les deux en 5 étapes.
- Terraform est **multi-cloud** : même projet pour Azure, AWS ou Hetzner
  (un dossier par fournisseur, mêmes sorties).

### 3. L'application en ligne (2 min)

Navigateur : `http://<IP>/docs` → `POST /notes` → **Try it out** → **Execute**,
puis `GET /notes`. Ou en terminal :

```bash
curl http://$IP/health
curl -X POST http://$IP/notes -H 'Content-Type: application/json' \
     -d '{"title":"Démo","content":"Créée pendant l oral"}'
curl http://$IP/notes
```

> « La note est écrite dans PostgreSQL : si je redémarre l'application, elle est toujours là. »

### 4. La sécurité réseau (1 min)

```bash
curl -m 5 http://$IP:8000   # application : fermé depuis Internet
curl -m 5 http://$IP:5432   # base de données : fermée
ssh azureuser@$IP sudo ufw status   # pare-feu de la VM
```

> « Seuls les ports 80 (web) et 22 (SSH, limité à mon IP) sont ouverts. Double
> protection : pare-feu Azure (Terraform) + pare-feu de la VM (Ansible). Les secrets
> (mot de passe de la base) ne sont jamais dans Git. »

### 5. Idempotence : relancer ne casse rien (1-2 min)

```bash
./deploy.sh
```

Montrer : « Infrastructure déjà à jour » et `changed=0` dans le récapitulatif Ansible.

> « On peut relancer le script autant de fois qu'on veut : il ne recrée rien en double. »

### 6. Mise à jour de l'application en direct (2 min) — le moment fort

```bash
sed -i 's/^app_version: .*/app_version: "1.1.0"/' ansible/group_vars/all.yml
./deploy.sh
curl http://$IP/          # "version": "1.1.0"
```

> « Ansible ne modifie que ce qui a changé et redémarre l'application. »

(Après l'oral : `git checkout ansible/group_vars/all.yml` pour revenir en arrière.)

### 7. La destruction protégée (30 s)

```bash
./destroy.sh      # quand il demande le nom du projet, taper : non
```

> « Rien n'est supprimé sans taper explicitement le nom du projet. »

### 8. La CI/CD (2 min) — onglet Actions sur GitHub

- Chaque `push` lance : tests (sur un vrai PostgreSQL), lint Python, vérification
  Terraform, lint Ansible, ShellCheck.
- Le job **Déploiement** existe mais est **désactivé** tant que les secrets ne sont pas
  configurés (variable `DEPLOY_ENABLED`) : la CI ne crée jamais de ressources cloud.

### 9. Niveau 3 : load balancing (1 min, sans déployer)

Montrer `ansible/roles/haproxy/templates/haproxy.cfg.j2` :
- 1 VM HAProxy + 2 VM application + 1 base commune ;
- health check `GET /health` toutes les 5 s, une VM en panne est retirée automatiquement ;
- mise à jour VM par VM (`serial: 1`) → pas de coupure.

> « Pas déployé en permanence : 4 VM coûtent ~4 fois plus. Une variable suffit :
> `ARCHITECTURE=lb`. »

### 10. Conclusion (30 s)

Une commande pour déployer, une pour détruire, tout est versionné dans Git, testé par la
CI, et portable d'un cloud à l'autre.

---

## Questions probables

| Question | Réponse |
|----------|---------|
| Pourquoi Terraform **et** Ansible ? | Terraform crée l'infrastructure (déclaratif, garde un état) ; Ansible configure l'intérieur des machines. Chacun son rôle. |
| C'est quoi l'idempotence ? | Relancer donne le même résultat sans effet de bord : rien de recréé, rien de modifié inutilement. |
| Où est le mot de passe de la base ? | Généré automatiquement, stocké localement dans `.secrets/` (ignoré par Git), passé à Ansible par variable d'environnement, jamais affiché (`no_log`). |
| Pourquoi pas Docker ? | Sur une VM, un venv Python + systemd est plus simple. Docker est fourni en option pour le développement local (`docker compose up`). |
| Pourquoi la Suède et pas la France ? | L'abonnement Azure étudiant n'autorise que certaines régions. |
| Que se passe-t-il si la base tombe ? | `/health` renvoie 503 ; au niveau 3, HAProxy retire la VM concernée. |
| Et si deux VM créent les tables en même temps ? | La création est faite une seule fois par Ansible (`run_once`), pas au démarrage de l'app. |
| Combien ça coûte ? | ≈ 7-10 €/mois pour une VM (crédit étudiant), détruite après usage avec `./destroy.sh`. |

---

## Plan B (si Internet ou Azure ne répond pas)

Sur ton PC, avec Docker Desktop lancé (et, une fois pour toutes : Docker Desktop >
Settings > Resources > WSL integration > activer **Ubuntu-24.04**) :

```bash
cd ~/fastapi-deploy
docker compose up --build      # puis http://127.0.0.1:8000/docs
```

Et montrer la CI sur GitHub (déjà exécutée) + des captures d'écran prises la veille
(page `/docs`, sortie de `./deploy.sh`, onglet Actions vert).

## Après l'oral

```bash
./destroy.sh      # taper fastapi-demo pour confirmer → plus aucun coût
```
