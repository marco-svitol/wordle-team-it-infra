variable "environment" {
  type    = string
  default = "beta"
}

variable "resource_group_name" {
  type = string
}

variable "storage_account_name" {
  type = string
}

variable "function_app_name" {
  type = string
}

variable "sql_server_name" {
  type = string
}

variable "sql_database_name" {
  type    = string
  default = "wordle-team-it"
}

variable "operational_tenant_id" {
  type = string
}

variable "sql_admin_login" {
  type        = string
  description = "Display name of the Entra SQL administrator in the operational tenant."
}

variable "sql_admin_object_id" {
  type = string
}

variable "pages_origin" {
  type    = string
  default = "https://marco-svitol.github.io"
}

variable "pages_additional_origins" {
  type        = set(string)
  default     = []
  nullable    = false
  description = "Additional HTTPS origins for the Pages frontend."

  validation {
    condition     = alltrue([for origin in var.pages_additional_origins : can(regex("^https://[a-zA-Z0-9.-]+(:[0-9]+)?$", origin))])
    error_message = "Use HTTPS origins without a path, wildcard or trailing slash."
  }
}

variable "application_oidc_subject" {
  type     = string
  nullable = false

  validation {
    condition     = length(trimspace(var.application_oidc_subject)) > 0
    error_message = "The application OIDC subject must not be empty."
  }
}

variable "vnet_address_space" {
  type    = string
  default = "10.40.0.0/16"
}

variable "integration_subnet_prefix" {
  type    = string
  default = "10.40.0.0/26"
}