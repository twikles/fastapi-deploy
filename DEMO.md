# Guide de démonstration (oral, ~10-15 min)

Toutes les commandes se lancent dans **Ubuntu 24.04** (menu Démarrer), depuis le projet :

```bash
cd ~/fastapi-deploy
IP=$(terraform -chdir=terraform/azure output -raw entrypoint_ip)   # adresse du load balancer
echo $IP
```

---

## Préparation (la veille et 15 min avant)

- [ ] L'infrastructure tourne : `curl http://$IP/health` répond `{"status":"ok","database":"ok",...}`.
- [ ] Si elle a été détruite : `ansible-playbook deploy.yml` (≈ 15 min avec la base managée)
      **la veille**, pas pendant l'oral.
- [ ] Session Azure active : `az account show -o table` (sinon `az login --use-device-code`).
- [ ] **Sur le réseau de l'école**, tester SSH : `ssh azureuser@$IP hostname`. Beaucoup de
      réseaux d'école bloquent le port 22 : dans ce cas, passer sur le **partage de
      connexion du téléphone** pour les étapes qui utilisent `ssh` ou `deploy.yml`
      (le site web, lui, marche sur n'importe quel réseau).
- [ ] Onglets ouverts dans le navigateur :
      `http://<IP>/docs`, le dépôt GitHub, l'onglet **Actions** du dépôt.
- [ ] Le prof a accès au dépôt (privé) : GitHub > Settings > Collaborators > Add people.
- [ ] Plan B prêt (voir en bas).

---

## Déroulé

### 1. Le problème et l'objectif (1 min)

> « Déployer une application web avec sa base de données de façon **automatisée,
> reproductible et sûre** : une seule commande crée les serveurs, les configure et vérifie
> que tout marche. »

### 2. L'architecture (2 min) — montrer le schéma du README

```
                        ┌──► app-1 (FastAPI) ──┐
Internet ──:80──► lb (HAProxy)                 ├──► PostgreSQL managé (Azure)
                        └──► app-2 (FastAPI) ──┘
```

Les points à dire :
- **FastAPI** : l'API (créer / lire / supprimer des notes) + route `/health`.
- **Terraform** crée l'infrastructure sur Azure : 3 VM, réseau, pare-feu, IP, base managée.
- **Ansible** configure les VM (paquets, application, HAProxy, pare-feu)
  **et pilote Terraform** : tout part de `ansible-playbook deploy.yml`.
- Base **managée** plutôt qu'une 4e VM : autorisé par le sujet, et l'abonnement étudiant
  limite à 6 vCPU et 3 IP publiques par région.
- Terraform est **multi-cloud** : même projet pour Azure, AWS ou Hetzner
  (un dossier par fournisseur, mêmes sorties).

### 3. Le « seul script » (1 min) — ouvrir `deploy.yml`

> « Une commande, quatre étapes : je lis ma configuration, Terraform crée ou met à jour
> les serveurs, je génère l'inventaire à partir de ce que Terraform a créé, puis je
> configure les serveurs et je vérifie que l'API répond. »

### 4. L'application en ligne (2 min)

Navigateur : `http://<IP>/docs` → `POST /notes` → **Try it out** → **Execute**,
puis `GET /notes`. Ou en terminal :

```bash
curl http://$IP/health
curl -X POST http://$IP/notes -H 'Content-Type: application/json' \
     -d '{"title":"Démo","content":"Créée pendant l oral"}'
curl http://$IP/notes
```

### 5. Le load balancing et la panne (2-3 min) — le moment fort

```bash
for i in 1 2 3 4; do curl -s -o /dev/null -D - http://$IP/health | grep -i x-instance; done
```

> « Les requêtes alternent entre app-1 et app-2, et les deux lisent la même base. »

Simuler une panne :

```bash
APP1=$(terraform -chdir=terraform/azure output -json servers | python3 -c 'import json,sys; print(json.load(sys.stdin)["app-1"]["public_ip"])')
ssh azureuser@$APP1 sudo systemctl stop fastapi-app
sleep 15
for i in 1 2 3 4; do curl -s -w '  (HTTP %{http_code})\n' http://$IP/health; done
ssh azureuser@$APP1 sudo systemctl start fastapi-app
```

> « app-1 est en panne : HAProxy l'a retirée grâce au health check, le site répond
> toujours (200) via app-2. Quand elle revient, elle est réintégrée automatiquement. »

### 6. La sécurité réseau (1 min)

```bash
curl -m 5 http://$APP1:8000   # application : fermée depuis Internet (seul le LB y accède)
ssh azureuser@$IP sudo ufw status
```

> « Seuls le port 80 du load balancer et SSH (par clé uniquement, sans mot de passe)
> sont ouverts. Double protection : pare-feu Azure (Terraform) + pare-feu des VM (Ansible).
> La base n'accepte que les deux VM app, en TLS. Aucun secret n'est dans Git. »

### 7. Idempotence : relancer ne casse rien (2 min)

```bash
ansible-playbook deploy.yml
```

Montrer : « Infrastructure déjà à jour » et `changed=0` dans le récapitulatif.

> « On peut relancer autant de fois qu'on veut : rien n'est recréé en double. »

### 8. Mise à jour sans coupure (2 min)

```bash
sed -i 's/^app_version: .*/app_version: "1.1.0"/' ansible/inventory/group_vars/all.yml
ansible-playbook deploy.yml
curl http://$IP/          # "version": "1.1.0"
```

> « Ansible met à jour les VM **une par une** (`serial: 1`) : pendant que app-1
> redémarre, app-2 sert les clients. »

(Après l'oral : `git checkout ansible/inventory/group_vars/all.yml` pour revenir en arrière.)

### 9. La destruction protégée (30 s)

```bash
ansible-playbook destroy.yml      # quand il demande le nom du projet, taper : non
```

> « Rien n'est supprimé sans taper explicitement le nom du projet. »

### 10. La CI/CD (2 min) — onglet Actions sur GitHub

- Chaque `push` lance : tests (sur un vrai PostgreSQL), lint Python, vérification
  Terraform, lint Ansible.
- Puis le job **Déploiement** lance **le même `ansible-playbook deploy.yml`** sur les
  serveurs Azure : un `git push` met l'application à jour en production.
- La clé SSH et le mot de passe sont des **secrets GitHub** chiffrés, jamais dans le code.

### 11. Conclusion (30 s)

Une commande pour déployer, une pour détruire, tout est versionné dans Git, testé et
déployé par la CI, et portable d'un cloud à l'autre.

---

## Questions probables

| Question | Réponse |
|----------|---------|
| Pourquoi Terraform **et** Ansible ? | Terraform crée l'infrastructure (déclaratif, garde un état) ; Ansible configure l'intérieur des machines et orchestre le tout. Chacun son rôle. |
| Pourquoi Ansible pilote Terraform et pas l'inverse ? | Terraform sait créer des machines, pas les configurer. Ansible sait enchaîner les deux, avec le module officiel `community.general.terraform`. |
| C'est quoi l'idempotence ? | Relancer donne le même résultat sans effet de bord : rien de recréé, rien de modifié inutilement (`changed=0`). |
| Où est le mot de passe de la base ? | Généré automatiquement, stocké localement dans `.secrets/` (ignoré par Git), jamais affiché (`no_log`) ; dans GitHub, c'est un secret chiffré. |
| Pourquoi une base managée ? | Le sujet l'autorise, Azure gère sauvegardes et mises à jour, et les quotas étudiants ne permettent pas 4 VM. |
| Pourquoi la base est en Espagne ? | Azure manquait de capacité pour ce type de base en Suède ; la région est une simple variable (`db_location`). |
| Pourquoi pas Docker ? | Sur une VM, un venv Python + systemd est plus simple. Docker est fourni en option pour le développement local (`docker compose up`). |
| Que se passe-t-il si une VM tombe ? | HAProxy la détecte via `/health` (toutes les 5 s) et envoie le trafic sur l'autre. |
| Et si deux VM créent les tables en même temps ? | La création est faite une seule fois par Ansible (`run_once`), pas au démarrage de l'app. |
| Combien ça coûte ? | ≈ 40 €/mois pour le niveau 3 (crédit étudiant), détruit après usage avec `destroy.yml`. |

---

## Plan B (si Internet ou Azure ne répond pas)

Sur ton PC, avec Docker Desktop lancé (et, une fois pour toutes : Docker Desktop >
Settings > Resources > WSL integration > activer **Ubuntu-24.04**) :

```bash
cd ~/fastapi-deploy
docker compose up --build      # puis http://127.0.0.1:8000/docs
```

Et montrer la CI sur GitHub (déjà exécutée) + des captures d'écran prises la veille
(page `/docs`, sortie de `ansible-playbook deploy.yml`, onglet Actions vert).

## Après l'oral

```bash
ansible-playbook destroy.yml      # taper fastapi-demo pour confirmer → plus aucun coût
```
