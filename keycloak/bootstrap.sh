#!/usr/bin/env bash

set -euo pipefail

: "${BOOTSTRAP_ADMIN_USERNAME:?}" "${BOOTSTRAP_ADMIN_PASSWORD:?}"
: "${ADMIN_USERNAME:?}" "${ADMIN_PASSWORD:?}" "${TOFU_CLIENT_SECRET:?}"
: "${PUBLIC_SCHEME:?}"

readonly KCADM=/opt/keycloak/bin/kcadm.sh
readonly SERVER=http://keycloak:8080
readonly REALM=master
readonly TOFU_CLIENT_ID=tofu
readonly CONFIG=/tmp/kcadm.config

log() { 
  printf 'keycloak-bootstrap: %s\n' "$*"; 
}

fail() { 
  log "$*" >&2; exit 1; 
}

kc() { 
  "$KCADM" "$@" --config "$CONFIG"; 
}

login_as_tofu() {
  kc config credentials --server "$SERVER" --realm "$REALM" \
    --client "$TOFU_CLIENT_ID" --secret "$TOFU_CLIENT_SECRET" >/dev/null 2>&1 \
    && kc get "realms/$REALM" --fields realm >/dev/null 2>&1
}

login_as_bootstrap_admin() {
  kc config credentials --server "$SERVER" --realm "$REALM" \
    --user "$BOOTSTRAP_ADMIN_USERNAME" --password "$BOOTSTRAP_ADMIN_PASSWORD" >/dev/null 2>&1
}

user_id() {
  kc get users -r "$REALM" -q exact=true -q "username=$1" --fields id --format csv --noquotes
}

client_id_of() {
  kc get clients -r "$REALM" -q "clientId=$1" --fields id --format csv --noquotes
}

ensure_admin() {
  if [[ -z "$(user_id "$ADMIN_USERNAME")" ]]; then
    kc create users -r "$REALM" -s "username=$ADMIN_USERNAME" -s enabled=true >/dev/null 2>&1
    log "created admin user $ADMIN_USERNAME"
  fi

  kc set-password -r "$REALM" --username "$ADMIN_USERNAME" --new-password "$ADMIN_PASSWORD"
  kc add-roles -r "$REALM" --uusername "$ADMIN_USERNAME" --rolename admin
}

scope_id_of() {
  local id name

  while IFS=, read -r id name; do
    if [[ "$name" == "$1" ]]; then echo "$id"; fi
  done < <(kc get client-scopes -r "$REALM" --fields id,name --format csv --noquotes)
}

ensure_tofu_client() {
  local id scope_id
  id="$(client_id_of "$TOFU_CLIENT_ID")"

  if [[ -z "$id" ]]; then
    kc create clients -r "$REALM" \
      -s "clientId=$TOFU_CLIENT_ID" -s enabled=true -s publicClient=false \
      -s serviceAccountsEnabled=true -s standardFlowEnabled=false \
      -s directAccessGrantsEnabled=false -s "secret=$TOFU_CLIENT_SECRET" >/dev/null 2>&1
    log "created client $TOFU_CLIENT_ID"
  else
    kc update "clients/$id" -r "$REALM" -s "secret=$TOFU_CLIENT_SECRET"
    log "rotated secret of client $TOFU_CLIENT_ID"
  fi

  id="$(client_id_of "$TOFU_CLIENT_ID")"
  scope_id="$(scope_id_of kc-admin-api)"
  [[ -n "$scope_id" ]] || fail "client scope kc-admin-api not found"
  kc update "clients/$id/default-client-scopes/$scope_id" -r "$REALM" -b '{}'

  kc add-roles -r "$REALM" --uusername "service-account-$TOFU_CLIENT_ID" --rolename admin
}

delete_bootstrap_admin() {
  local id
  id="$(user_id "$BOOTSTRAP_ADMIN_USERNAME")"
  if [[ -n "$id" ]]; then
    kc delete "users/$id" -r "$REALM"
    log "deleted temporary admin $BOOTSTRAP_ADMIN_USERNAME"
  fi
}

# HTTPS is required only where the stack is served over HTTPS. In dev the traffic is plain
# HTTP over Tailscale, and Keycloak does not treat Tailscale addresses (100.64.0.0/10) as private.
ensure_master_ssl() {
  local ssl=external
  [[ "$PUBLIC_SCHEME" == https ]] || ssl=none
  kc update "realms/$REALM" -s "sslRequired=$ssl"
  log "master realm: sslRequired=$ssl"
}

main() {
  [[ "$ADMIN_USERNAME" != "$BOOTSTRAP_ADMIN_USERNAME" ]] \
    || fail "KEYCLOAK_ADMIN_USERNAME must differ from KEYCLOAK_BOOTSTRAP_ADMIN_USERNAME"

  if login_as_tofu; then
    ensure_master_ssl
    log "already bootstrapped: client $TOFU_CLIENT_ID can log in"
    return
  fi

  login_as_bootstrap_admin \
    || fail "neither $TOFU_CLIENT_ID nor the bootstrap admin can log in; check KEYCLOAK_* in .env"

  ensure_admin
  ensure_tofu_client

  login_as_tofu || fail "client $TOFU_CLIENT_ID still cannot log in"
  delete_bootstrap_admin
  ensure_master_ssl
  log "done"
}

main "$@"
