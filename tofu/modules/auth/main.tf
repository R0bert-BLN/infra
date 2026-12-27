resource "keycloak_realm" "this" {
  realm        = var.realm
  display_name = var.display_name
  login_theme  = var.login_theme

  registration_allowed     = var.registration_allowed
  reset_password_allowed   = var.smtp != null
  verify_email             = var.smtp != null
  login_with_email_allowed = true
  duplicate_emails_allowed = false
  remember_me              = true

  ssl_required    = var.ssl_required
  password_policy = "length(12)"

  internationalization {
    supported_locales = var.locales.supported
    default_locale    = var.locales.default
  }

  dynamic "smtp_server" {
    for_each = var.smtp == null ? [] : [var.smtp]

    content {
      host              = smtp_server.value.host
      port              = smtp_server.value.port
      from              = smtp_server.value.from
      from_display_name = smtp_server.value.from_display_name
    }
  }

  security_defenses {
    brute_force_detection {
      permanent_lockout                = false
      max_login_failures               = 5
      wait_increment_seconds           = 60
      max_failure_wait_seconds         = 900
      failure_reset_time_seconds       = 43200
      quick_login_check_milli_seconds  = 1000
      minimum_quick_login_wait_seconds = 60
    }
  }
}

resource "keycloak_default_roles" "this" {
  realm_id      = keycloak_realm.this.id
  default_roles = ["offline_access", "uma_authorization", "account/view-profile", "account/manage-account"]
}

resource "keycloak_openid_client" "web" {
  count = var.web == null ? 0 : 1

  realm_id    = keycloak_realm.this.id
  client_id   = "web"
  name        = "Web"
  access_type = "CONFIDENTIAL"

  standard_flow_enabled        = true
  direct_access_grants_enabled = false

  valid_redirect_uris             = var.web.redirect_uris
  valid_post_logout_redirect_uris = var.web.post_logout_redirect_uris
  web_origins                     = var.web.web_origins
}

resource "keycloak_openid_client" "mobile" {
  count = var.mobile == null ? 0 : 1

  realm_id    = keycloak_realm.this.id
  client_id   = "mobile"
  name        = "Mobile"
  access_type = "PUBLIC"

  standard_flow_enabled        = true
  direct_access_grants_enabled = false
  pkce_code_challenge_method   = "S256"

  valid_redirect_uris             = var.mobile.redirect_uris
  valid_post_logout_redirect_uris = var.mobile.post_logout_redirect_uris
}

resource "keycloak_openid_client" "api" {
  count = var.api == null ? 0 : 1

  realm_id    = keycloak_realm.this.id
  client_id   = "api"
  name        = "API"
  access_type = "CONFIDENTIAL"

  standard_flow_enabled        = false
  direct_access_grants_enabled = false
  service_accounts_enabled     = true
}

data "keycloak_openid_client" "realm_management" {
  count = var.api == null ? 0 : 1

  realm_id  = keycloak_realm.this.id
  client_id = "realm-management"
}

resource "keycloak_openid_client_service_account_role" "api" {
  for_each = var.api == null ? toset([]) : toset(var.api.admin_roles)

  realm_id                = keycloak_realm.this.id
  service_account_user_id = keycloak_openid_client.api[0].service_account_user_id
  client_id               = data.keycloak_openid_client.realm_management[0].id
  role                    = each.value
}

resource "keycloak_openid_audience_protocol_mapper" "api" {
  for_each = local.api_consumers

  realm_id                 = keycloak_realm.this.id
  client_id                = local.client_ids[each.key]
  name                     = "api-audience"
  included_client_audience = keycloak_openid_client.api[0].client_id
  add_to_id_token          = false
  add_to_access_token      = true
}
