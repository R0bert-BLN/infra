module "squadplay_dev" {
  source = "../../modules/project"

  name         = "squadplay"
  env          = "dev"
  keycloak_url = local.keycloak_url
  postgres     = local.postgres
  smtp         = local.smtp

  database = {}

  auth = {
    display_name = "Squadplay"
    locales      = { default = "ro", supported = ["ro", "en"] }
    api          = {}

    mobile = {
      redirect_uris             = ["com.squadplay.app:/callback"]
      post_logout_redirect_uris = ["com.squadplay.app:/logout"]
    }
  }
}

output "squadplay_database_url" {
  value     = module.squadplay_dev.database_url
  sensitive = true
}

output "squadplay_issuer_url" {
  value = module.squadplay_dev.issuer_url
}

output "squadplay_mobile_client_id" {
  value = module.squadplay_dev.mobile_client_id
}

output "squadplay_api_client_id" {
  value = module.squadplay_dev.api_client_id
}

output "squadplay_api_client_secret" {
  value     = module.squadplay_dev.api_client_secret
  sensitive = true
}

module "squadplay_test" {
  source = "../../modules/project"

  name         = "squadplay"
  env          = "test"
  keycloak_url = local.keycloak_url
  postgres     = local.postgres

  database = {}
}

output "squadplay_test_database_url" {
  value     = module.squadplay_test.database_url
  sensitive = true
}
