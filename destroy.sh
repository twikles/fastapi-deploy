#!/usr/bin/env bash
# Destruction de l'infrastructure créée par deploy.sh.
# Toujours précédée d'une confirmation explicite : il faut taper le nom du projet.
# En non interactif uniquement : CONFIRM_DESTROY=<nom-du-projet> ./destroy.sh
set -Eeuo pipefail

# shellcheck source=scripts/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/scripts/lib.sh"
trap 'on_error $LINENO' ERR

step "Vérification de la configuration"
load_config

if [[ "$PROVIDER" == "existing" ]]; then
  info "PROVIDER=existing : deploy.sh n'a créé aucune ressource, rien à détruire."
  info "Pour nettoyer la VM, supprimez-la depuis votre fournisseur."
  exit 0
fi

require_cmd terraform "Installez Terraform >= 1.5."
check_provider_credentials
export_tf_vars
terraform -chdir="$TF_DIR" init -input=false >/dev/null

if [[ -z "$(terraform -chdir="$TF_DIR" state list 2>/dev/null)" ]]; then
  ok "Aucune ressource dans l'état Terraform ($PROVIDER) : rien à détruire."
  exit 0
fi

step "Ressources qui seront SUPPRIMÉES"
terraform -chdir="$TF_DIR" plan -destroy -input=false -out=destroy.tfplan

warn "Cette opération est irréversible : les VM et les données de la base seront perdues."
if ! confirm_exact "Tapez le nom du projet ($PROJECT) pour confirmer la destruction : " \
  "$PROJECT" "${CONFIRM_DESTROY:-}"; then
  rm -f "$TF_DIR/destroy.tfplan"
  die "confirmation incorrecte ou absente : rien n'a été supprimé."
fi

step "Destruction"
terraform -chdir="$TF_DIR" apply -input=false destroy.tfplan
rm -f "$TF_DIR/destroy.tfplan" "$INVENTORY_FILE"
ok "Infrastructure détruite."
info "Le mot de passe de la base reste dans .secrets/db_password (supprimez-le si vous n'en avez plus besoin)."
