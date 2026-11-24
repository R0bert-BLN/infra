locals {
  api_consumers = {
    for name, client in { web = var.web, mobile = var.mobile } : name => name
    if client != null && var.api != null
  }

  client_ids = {
    web    = one(keycloak_openid_client.web[*].id)
    mobile = one(keycloak_openid_client.mobile[*].id)
  }
}
