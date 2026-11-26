#!/usr/bin/env bash
set -euo pipefail

# Deploys o stack Immich no namespace homelab.
# Ordem importa:
#   1. namespace tem de existir antes do server dry-run de objetos namespaced
#   2. StorageClass + PVs antes dos PVCs/pods (binding WaitForFirstConsumer)
# O Secret passa por envsubst (NEEDS_SUBST) para injetar IMMICH_DB_PASSWORD.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=lib.sh
source "$SCRIPT_DIR/lib.sh"

K8S="$ROOT_DIR/k8s"
IMMICH="$K8S/immich"

NAMESPACE="$K8S/namespace.yml"
STORAGE="$IMMICH/storage.yml"
SECRET="$IMMICH/secret.yml"
CONFIGMAP="$IMMICH/configmap.yml"
POSTGRES="$IMMICH/postgres.yml"
VALKEY="$IMMICH/valkey.yml"
SERVER="$IMMICH/immich-server.yml"

# Só o Secret precisa de substituição. Whitelist: só esta var é tocada.
NEEDS_SUBST="$SECRET"
SUBST_VARS='$IMMICH_DB_PASSWORD'

# Apps (secret primeiro para o env estar disponível aos pods logo no arranque).
APP_MANIFESTS=("$SECRET" "$CONFIGMAP" "$POSTGRES" "$VALKEY" "$SERVER")

log "=== Immich ==="

load_env
require_env IMMICH_DB_PASSWORD

# 1. Client dry-run (offline, estrutura). Secret com placeholder passa na mesma.
client_dry_run "$NAMESPACE" "$STORAGE" "${APP_MANIFESTS[@]}"

# 2. Namespace + storage primeiro (ver cabeçalho).
apply_manifests "$NAMESPACE"
apply_manifests "$STORAGE"

# 3. Server dry-run dos objetos namespaced (ns já existe).
#    Secret fica de fora: tem placeholder por substituir, validado no apply.
server_dry_run "$CONFIGMAP" "$POSTGRES" "$VALKEY" "$SERVER"

# 4. Apply real. Secret vai por envsubst (está em NEEDS_SUBST).
apply_manifests "${APP_MANIFESTS[@]}"

# 5. Esperar os deployments ficarem disponíveis.
for d in immich-postgres immich-valkey immich-server; do
  log "Rollout: $d"
  kubectl -n homelab rollout status "deploy/$d" --timeout=180s
done

log "Immich deployed. Acesso: http://100.86.124.119:30283 (via Tailscale)"
