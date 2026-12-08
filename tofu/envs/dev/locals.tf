locals {
  keycloak_url = "${var.public_scheme}://auth.${var.domain}"

  postgres = {
    host = "postgres"
    port = 5432
  }

  smtp = {
    host        = "mailpit"
    port        = 1025
    from_domain = var.domain
  }
}
