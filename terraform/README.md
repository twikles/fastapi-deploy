# Terraform : un dossier par fournisseur, un contrat commun

Chaque sous-dossier (`hetzner/`, `aws/`, `azure/`) est une configuration Terraform autonome
qui crée les VM pour l'architecture demandée et expose **les mêmes sorties** :

| Sortie              | Contenu                                                       |
|---------------------|---------------------------------------------------------------|
| `ansible_inventory` | inventaire Ansible prêt à l'emploi (groupes app, db, proxy, lb) |
| `entrypoint_ip`     | IP publique à appeler : la VM unique, ou le load balancer      |
| `ssh_user`          | utilisateur SSH des images                                     |
| `servers`           | détail des VM (rôle, IP publique, IP privée)                   |

Variables communes : `project`, `architecture` (`single` | `lb`),
`ssh_public_key_path`, `ssh_allowed_cidrs`.

`deploy.yml` ne connaît que ce contrat : il lance `terraform apply` dans
`terraform/$PROVIDER`, lit `ansible_inventory` et `entrypoint_ip`, puis appelle Ansible.

## Ajouter un fournisseur

1. Copier `hetzner/` vers `terraform/<nom>/`.
2. Remplacer les ressources par celles du fournisseur (VM, clé SSH, pare-feu,
   réseau privé), en gardant les mêmes variables et sorties.
3. Construire `local.hosts` (map nom → `{role, public_ip, private_ip}`) et le
   passer au gabarit `../templates/inventory.tftpl`.
4. Ajouter la vérification des identifiants dans `check_provider_credentials`
   de `deploy.yml`.

Image attendue : **Ubuntu 24.04 LTS** (les rôles Ansible utilisent `apt`).

## État Terraform

L'état est local (`terraform/<fournisseur>/terraform.tfstate`, ignoré par Git).
Il est indispensable pour que `deploy.yml` puisse être relancé sans recréer les VM
et pour que `destroy.yml` sache quoi supprimer : ne le supprimez pas. Pour travailler
à plusieurs ou depuis la CI, configurez un backend distant (bloc `backend` commenté
dans `versions.tf`).
