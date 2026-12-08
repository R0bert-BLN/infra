variable "name" {
  description = "Project name"
  type        = string
}

variable "env" {
  description = "Environment"
  type        = string
}

variable "keycloak_url" {
  description = "Public Keycloak URL used to build the issuer URL"
  type        = string
}

variable "postgres" {
  description = "Postgres server shared by every project in this environment, as seen from containers"
  type = object({
    host = string
    port = optional(number, 5432)
  })
}

variable "smtp" {
  description = "Mail server shared by every realm in this environment. null = no emails"
  type = object({
    host        = string
    port        = optional(number, 25)
    from_domain = string
  })
  default = null
}

variable "database" {
  description = "Postgres role and database. null = the project has no database"
  type = object({
    connection_limit = optional(number, 20)
  })
  default = null
}

variable "auth" {
  description = "Keycloak realm and OIDC clients. null = the project has no login"
  type = object({
    display_name         = optional(string)
    registration_allowed = optional(bool, true)

    email_from      = optional(string)
    email_from_name = optional(string)

    login_theme = optional(string)

    locales = optional(object({
      default   = string
      supported = list(string)
    }), { default = "en", supported = ["en"] })

    web = optional(object({
      redirect_uris             = list(string)
      post_logout_redirect_uris = optional(list(string), [])
      web_origins               = optional(list(string), ["+"])
    }))

    mobile = optional(object({
      redirect_uris             = list(string)
      post_logout_redirect_uris = optional(list(string), [])
    }))

    api = optional(object({
      admin_roles = optional(list(string), ["view-users", "manage-users"])
    }))
  })
  default = null
}
