locals {
  keycloak_url = "${var.public_scheme}://auth.${var.domain}"

  smtp = {
    host        = "mailpit"
    port        = 1025
    from_domain = "localhost"
  }
}
