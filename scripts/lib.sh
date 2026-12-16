#!/usr/bin/env bash
# Fonctions partagées par deploy.sh et destroy.sh. Ce fichier est sourcé, pas exécuté.
# Les variables définies ici sont utilisées par les scripts qui le sourcent :
# shellcheck disable=SC2034

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CONFIG_FILE="${CONFIG_FILE:-$ROOT_DIR/deploy.env}"
SECRETS_DIR="$ROOT_DIR/.secrets"
INVENTORY_FILE="$ROOT_DIR/ansible/inventory/hosts.ini"

if [[ -t 1 ]]; then
  C_BLUE=$'\e[1;34m' C_GREEN=$'\e[1;32m' C_YELLOW=$'\e[1;33m' C_RED=$'\e[1;31m' C_RESET=$'\e[0m'
else
  C_BLUE="" C_GREEN="" C_YELLOW="" C_RED="" C_RESET=""
fi

step() { printf '\n%s==> %s%s\n' "$C_BLUE" "$*" "$C_RESET"; }
info() { printf '    %s\n' "$*"; }
ok()   { printf '%s    ✔ %s%s\n' "$C_GREEN" "$*" "$C_RESET"; }
warn() { printf '%s    ⚠ %s%s\n' "$C_YELLOW" "$*" "$C_RESET" >&2; }
die()  { printf '\n%s✘ ERREUR : %s%s\n' "$C_RED" "$*" "$C_RESET" >&2; exit 1; }

on_error() {
  local code=$? line=$1
  printf '\n%s✘ Échec (code %s) à la ligne %s de %s.%s\n' \
    "$C_RED" "$code" "$line" "$(basename "$0")" "$C_RESET" >&2
  printf '  Corrigez le problème ci-dessus puis relancez la commande : elle est idempotente.\n' >&2
}

require_cmd() {
  local cmd=$1 hint=$2
  command -v "$cmd" >/dev/null 2>&1 || die "commande '$cmd' introuvable. $hint"
}

# Charge deploy.env (s'il existe) puis applique les valeurs par défaut.
# Les variables déjà présentes dans l'environnement (ex. en CI) restent prioritaires.
load_config() {
  if [[ -f "$CONFIG_FILE" ]]; then
    # Mémorise les variables du fichier déjà définies dans l'environnement...
    local line name kv
    local -a keep=()
    while IFS= read -r line || [[ -n "$line" ]]; do
      [[ "$line" =~ ^[[:space:]]*(export[[:space:]]+)?([A-Za-z_][A-Za-z0-9_]*)= ]] || continue
      name="${BASH_REMATCH[2]}"
      [[ -n "${!name+x}" ]] && keep+=("$name=${!name}")
    done <"$CONFIG_FILE"
    set -a
    # shellcheck disable=SC1090
    source "$CONFIG_FILE"
    set +a
    # ... et les restaure : l'environnement est prioritaire sur le fichier.
    for kv in ${keep[@]+"${keep[@]}"}; do
      export "${kv%%=*}=${kv#*=}"
    done
    info "Configuration chargée depuis $(basename "$CONFIG_FILE")"
  elif [[ -z "${PROVIDER:-}" ]]; then
    die "fichier de configuration introuvable : $CONFIG_FILE
  Créez-le à partir de l'exemple :
    cp deploy.env.example deploy.env
  puis éditez-le (au minimum PROVIDER)."
  fi

  PROJECT="${PROJECT:-fastapi-demo}"
  ARCHITECTURE="${ARCHITECTURE:-single}"
  SSH_KEY_PATH="${SSH_KEY_PATH:-$HOME/.ssh/id_ed25519}"
  SSH_KEY_PATH="${SSH_KEY_PATH/#\~/$HOME}"
  SSH_ALLOWED_CIDRS="${SSH_ALLOWED_CIDRS:-0.0.0.0/0,::/0}"
  AUTO_APPROVE="${AUTO_APPROVE:-false}"

  case "${PROVIDER:-}" in
    hetzner|aws|azure|existing) ;;
    "") die "PROVIDER n'est pas défini dans $(basename "$CONFIG_FILE") (hetzner, aws, azure ou existing)." ;;
    *)  die "PROVIDER='$PROVIDER' inconnu. Valeurs possibles : hetzner, aws, azure, existing." ;;
  esac
  case "$ARCHITECTURE" in
    single|lb) ;;
    *) die "ARCHITECTURE='$ARCHITECTURE' inconnue. Valeurs possibles : single, lb." ;;
  esac
  [[ "$PROJECT" =~ ^[a-z][a-z0-9-]{1,30}$ ]] \
    || die "PROJECT='$PROJECT' invalide : minuscules, chiffres et tirets (2 à 31 caractères)."

  TF_DIR="$ROOT_DIR/terraform/$PROVIDER"
}

check_provider_credentials() {
  case "$PROVIDER" in
    hetzner)
      # Facultatif : jeton rangé hors du dépôt, dans un fichier lisible par vous seul.
      local token_file="${HCLOUD_TOKEN_FILE:-$HOME/.config/fastapi-deploy/hcloud_token}"
      if [[ -z "${HCLOUD_TOKEN:-}" && -s "$token_file" ]]; then
        HCLOUD_TOKEN="$(<"$token_file")"
        export HCLOUD_TOKEN
        info "Jeton Hetzner lu dans $token_file"
      fi
      [[ -n "${HCLOUD_TOKEN:-}" ]] || die "HCLOUD_TOKEN n'est pas défini.
  Créez un jeton (Hetzner Console > projet > Security > API tokens, droits Read & Write)
  puis : export HCLOUD_TOKEN=...   (ne le mettez pas dans un fichier versionné)"
      ;;
    aws)
      if [[ -z "${AWS_PROFILE:-}" && -z "${AWS_ACCESS_KEY_ID:-}" \
            && ! -f "$HOME/.aws/credentials" && ! -f "$HOME/.aws/config" ]]; then
        die "aucun identifiant AWS trouvé.
  Configurez-les avec 'aws configure' (ou AWS_PROFILE / AWS_ACCESS_KEY_ID + AWS_SECRET_ACCESS_KEY)."
      fi
      ;;
    azure)
      require_cmd az "Installez Azure CLI : https://learn.microsoft.com/cli/azure/install-azure-cli-linux"
      if [[ -z "${ARM_SUBSCRIPTION_ID:-}" ]]; then
        ARM_SUBSCRIPTION_ID="$(az account show --query id -o tsv 2>/dev/null || true)"
        [[ -n "$ARM_SUBSCRIPTION_ID" ]] || die "aucune session Azure active.
  Connectez-vous une fois avec :  az login --use-device-code"
        export ARM_SUBSCRIPTION_ID
        info "Abonnement Azure : $(az account show --query name -o tsv)"
      fi
      ;;
  esac
}

# Exporte les variables lues par Terraform (TF_VAR_*).
export_tf_vars() {
  local cidrs="" c
  local -a cidr_list
  IFS=',' read -ra cidr_list <<<"$SSH_ALLOWED_CIDRS"
  for c in "${cidr_list[@]}"; do
    c="${c// /}"
    [[ -n "$c" ]] && cidrs+="\"$c\","
  done
  export TF_VAR_project="$PROJECT"
  export TF_VAR_architecture="$ARCHITECTURE"
  export TF_VAR_ssh_public_key_path="$SSH_KEY_PATH.pub"
  export TF_VAR_ssh_allowed_cidrs="[${cidrs%,}]"
  export TF_IN_AUTOMATION=1
}

# Demande de taper une valeur exacte ; en mode non interactif, exige une variable.
confirm_exact() {
  local prompt=$1 expected=$2 env_value=${3:-}
  if [[ "$env_value" == "$expected" ]]; then
    return 0
  fi
  if [[ ! -t 0 ]]; then
    return 1
  fi
  local answer
  read -r -p "$prompt" answer
  [[ "$answer" == "$expected" ]]
}
