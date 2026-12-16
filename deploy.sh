#!/usr/bin/env bash
# Déploiement complet en une commande :
#   1. vérification des prérequis et de la configuration
#   2. création / mise à jour de l'infrastructure (Terraform)
#   3. récupération des adresses des VM
#   4. déploiement de l'application (Ansible)
#   5. vérification du service
#
# Relançable à volonté : Terraform ne recrée rien d'existant, Ansible est idempotent.
# Usage : ./deploy.sh            (configuration lue dans deploy.env)
#         CONFIG_FILE=autre.env ./deploy.sh
set -Eeuo pipefail

# shellcheck source=scripts/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/scripts/lib.sh"
trap 'on_error $LINENO' ERR

# ---------------------------------------------------------------------------
step "1/5 Vérification des prérequis et de la configuration"
load_config
info "Fournisseur : $PROVIDER | architecture : $ARCHITECTURE | projet : $PROJECT"

require_cmd ansible-playbook "Installez Ansible : pipx install --include-deps ansible  (ou python3 -m pip install --user ansible)"
require_cmd ansible-galaxy "Installez Ansible (voir README)."
require_cmd ssh "Installez un client OpenSSH."
require_cmd curl "Installez curl."

[[ -f "$SSH_KEY_PATH" ]] || die "clé SSH privée introuvable : $SSH_KEY_PATH
  Créez-en une : ssh-keygen -t ed25519 -f $SSH_KEY_PATH
  ou indiquez la vôtre via SSH_KEY_PATH dans deploy.env."

if [[ "$PROVIDER" == "existing" ]]; then
  [[ -n "${VM_HOST:-}" ]] || die "PROVIDER=existing nécessite VM_HOST (IP ou nom DNS de la VM)."
  [[ "$ARCHITECTURE" == "single" ]] \
    || die "PROVIDER=existing ne gère que ARCHITECTURE=single. Le niveau 3 passe par Terraform."
  VM_USER="${VM_USER:-ubuntu}"
else
  require_cmd terraform "Installez Terraform >= 1.5 : https://developer.hashicorp.com/terraform/install"
  check_provider_credentials
  [[ -f "$SSH_KEY_PATH.pub" ]] || die "clé SSH publique introuvable : $SSH_KEY_PATH.pub"
  [[ -d "$TF_DIR" ]] || die "dossier Terraform introuvable : $TF_DIR"
fi

# Secret de la base : fourni par l'environnement, sinon généré une fois et conservé
# dans .secrets/ (ignoré par Git) pour que les relances utilisent le même.
if [[ -z "${DB_PASSWORD:-}" ]]; then
  if [[ -s "$SECRETS_DIR/db_password" ]]; then
    DB_PASSWORD="$(<"$SECRETS_DIR/db_password")"
    info "Mot de passe de la base lu dans .secrets/db_password"
  else
    mkdir -p "$SECRETS_DIR"
    chmod 700 "$SECRETS_DIR"
    DB_PASSWORD="$(head -c 24 /dev/urandom | od -An -tx1 | tr -d ' \n')"
    (umask 077 && printf '%s' "$DB_PASSWORD" >"$SECRETS_DIR/db_password")
    info "Mot de passe de la base généré dans .secrets/db_password (à conserver)"
  fi
fi
[[ "$DB_PASSWORD" =~ ^[A-Za-z0-9_-]{16,}$ ]] \
  || die "DB_PASSWORD doit contenir au moins 16 caractères parmi A-Z a-z 0-9 _ -"
export DB_PASSWORD
ok "Prérequis et configuration valides"

# ---------------------------------------------------------------------------
step "2/5 Infrastructure (Terraform)"
if [[ "$PROVIDER" == "existing" ]]; then
  info "PROVIDER=existing : aucune ressource créée, VM fournie : $VM_HOST"
else
  export_tf_vars
  terraform -chdir="$TF_DIR" init -input=false >/dev/null
  ok "terraform init"

  plan_rc=0
  terraform -chdir="$TF_DIR" plan -input=false -detailed-exitcode -out=tfplan || plan_rc=$?
  case "$plan_rc" in
    0)
      ok "Infrastructure déjà à jour : rien à créer ni à modifier"
      ;;
    2)
      # Un plan qui SUPPRIME des ressources (ex. passage single -> lb) exige toujours
      # une confirmation explicite, même avec AUTO_APPROVE=true.
      destroy_count="$(terraform -chdir="$TF_DIR" show -no-color tfplan \
        | sed -n 's/^Plan: .* \([0-9][0-9]*\) to destroy.*/\1/p')"
      if [[ "${destroy_count:-0}" -gt 0 ]]; then
        warn "Ce plan SUPPRIME $destroy_count ressource(s) existante(s) (VM et données comprises)."
        if ! confirm_exact "Tapez le nom du projet ($PROJECT) pour accepter ces suppressions : " \
          "$PROJECT" "${CONFIRM_DESTROY:-}"; then
          rm -f "$TF_DIR/tfplan"
          die "suppressions refusées : rien n'a été modifié."
        fi
      fi
      if [[ "$AUTO_APPROVE" == "true" ]] \
        || confirm_exact "Appliquer ce plan (des ressources peuvent être facturées) ? Tapez 'oui' : " "oui"; then
        terraform -chdir="$TF_DIR" apply -input=false tfplan
        ok "Infrastructure créée / mise à jour"
      else
        rm -f "$TF_DIR/tfplan"
        die "plan non appliqué (pas de confirmation). En non interactif, définissez AUTO_APPROVE=true."
      fi
      ;;
    *)
      rm -f "$TF_DIR/tfplan"
      die "terraform plan a échoué (voir le message ci-dessus)."
      ;;
  esac
  rm -f "$TF_DIR/tfplan"
fi

# ---------------------------------------------------------------------------
step "3/5 Récupération des adresses et génération de l'inventaire Ansible"
mkdir -p "$(dirname "$INVENTORY_FILE")"
if [[ "$PROVIDER" == "existing" ]]; then
  cat >"$INVENTORY_FILE" <<EOF
# Généré par deploy.sh (PROVIDER=existing) : ne pas modifier à la main.
[all:vars]
ansible_user=$VM_USER
architecture=single

[app]
vm-1 ansible_host=$VM_HOST private_ip=127.0.0.1

[db]
vm-1

[proxy]
vm-1

[lb]
EOF
  ENTRYPOINT="$VM_HOST"
else
  terraform -chdir="$TF_DIR" output -raw ansible_inventory >"$INVENTORY_FILE"
  ENTRYPOINT="$(terraform -chdir="$TF_DIR" output -raw entrypoint_ip)"
fi
[[ -n "$ENTRYPOINT" ]] || die "impossible de déterminer l'adresse publique de la VM."
ok "Point d'entrée : $ENTRYPOINT (inventaire : ansible/inventory/hosts.ini)"

# ---------------------------------------------------------------------------
step "4/5 Déploiement de l'application (Ansible)"
export ANSIBLE_CONFIG="$ROOT_DIR/ansible/ansible.cfg"
ansible-galaxy collection install -r "$ROOT_DIR/ansible/requirements.yml" \
  -p "$ROOT_DIR/ansible/collections" >/dev/null
ok "Collections Ansible présentes"

# ANSIBLE_EXTRA_ARGS : options supplémentaires, ex. "-v" ou "--check --diff".
# shellcheck disable=SC2086
ansible-playbook -i "$INVENTORY_FILE" --private-key "$SSH_KEY_PATH" \
  "$ROOT_DIR/ansible/site.yml" ${ANSIBLE_EXTRA_ARGS:-}
ok "Playbook appliqué"

# ---------------------------------------------------------------------------
step "5/5 Vérification du service"
URL="http://$ENTRYPOINT"
healthy=false
for _ in $(seq 1 20); do
  if curl -fsS --max-time 5 "$URL/health" >/dev/null 2>&1; then
    healthy=true
    break
  fi
  sleep 3
done
$healthy || die "$URL/health ne répond pas. Voir la section Dépannage du README."
ok "$URL/health répond"

cat <<EOF

${C_GREEN}Déploiement terminé.${C_RESET}

  Application  : $URL/
  Documentation: $URL/docs
  Santé        : curl $URL/health

  Créer une note :
    curl -X POST $URL/notes -H 'Content-Type: application/json' -d '{"title":"Bonjour","content":"Depuis curl"}'
  Lister les notes :
    curl $URL/notes
EOF
if [[ "$ARCHITECTURE" == "lb" ]]; then
  cat <<EOF

  Répartition de charge (l'en-tête X-Instance change d'une requête à l'autre) :
    for i in 1 2 3 4; do curl -s -o /dev/null -D - $URL/health | grep -i x-instance; done
EOF
fi
