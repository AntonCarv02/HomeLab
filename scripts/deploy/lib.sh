#!/usr/bin/env bash
# Shared deploy helpers. Sourced by the per-service scripts and the orchestrator.
# Not meant to be run directly.

# --- logging ---
log()  { printf '\033[1;34m[deploy]\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m[warn]\033[0m %s\n' "$*"; }
err()  { printf '\033[1;31m[error]\033[0m %s\n' "$*" >&2; }

# --- repo root ---
# Resolved from this file's location (scripts/deploy/lib.sh), so it does not
# depend on the caller's cwd.
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"

# --- repo sync ---
# On manual runs, pull latest before doing anything else.
# Skipped in CI — actions/checkout already has the verified commit.
if [[ "${CI:-false}" != "true" ]]; then
  log "Pulling latest (CI not set — manual run)"
  git -C "$REPO_ROOT" pull
fi

# --- env loading ---
# Loads $REPO_ROOT/.env into the environment if present (local runs).
# In CI the vars are already injected as environment variables, so .env is absent
# and this is skipped — same script works in both contexts.
load_env() {
  local env_file="$REPO_ROOT/.env"
  if [[ -f "$env_file" ]]; then
    log "Loading $env_file"
    set -a
    # shellcheck disable=SC1090
    source "$env_file"
    set +a
  else
    log "$env_file not found — assuming variables are already in the environment (CI)"
  fi
}

# --- required vars ---
# Fails if any named variable is unset or empty. Call after load_env and before
# apply_manifests, so envsubst never renders an empty value into a Secret.
require_env() {
  local missing=0 v
  for v in "$@"; do
    if [[ -z "${!v:-}" ]]; then
      err "Required variable not set or empty: $v"
      missing=1
    fi
  done
  return "$missing"
}

# --- validation ---
# Client-side dry-run: offline structural/schema check, no cluster contact.
client_dry_run() {
  log "Client dry-run: $*"
  for f in "$@"; do
    kubectl apply --dry-run=client -f "$f" >/dev/null
  done
}

# Server-side dry-run: validates against the live cluster's real CRDs/admission,
# without persisting. Run only after any CRD-providing step (e.g. Helm) has run.
server_dry_run() {
  log "Server dry-run: $*"
  for f in "$@"; do
    kubectl apply --dry-run=server -f "$f" >/dev/null
  done
}

# --- apply ---
# Applies manifests for real. Files listed in NEEDS_SUBST are piped through
# envsubst (scoped to named vars only) so placeholders like ${IMMICH_DB_PASSWORD}
# are substituted from the environment; all others applied as-is.
apply_manifests() {
  log "Applying: $*"
  for f in "$@"; do
    if [[ " ${NEEDS_SUBST:-} " == *" $f "* ]]; then
      envsubst "$SUBST_VARS" < "$f" | kubectl apply -f -
    else
      kubectl apply -f "$f"
    fi
  done
}