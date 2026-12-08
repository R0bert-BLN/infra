variable "name" {
  description = "Name of both the role and the database"
  type        = string
}

variable "host" {
  description = "Postgres host as seen from the project's containers"
  type        = string
}

variable "port" {
  description = "Postgres port as seen from the project's containers"
  type        = number
}

variable "connection_limit" {
  description = "Max connections for the role"
  type        = number
}
