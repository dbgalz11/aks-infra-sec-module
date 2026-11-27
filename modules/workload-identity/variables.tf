variable "name" {
  description = "The identity's name (3-128 characters)."
  type        = string

  validation {
    condition     = length(var.name) >= 3 && length(var.name) <= 128
    error_message = "name must be 3-128 characters."
  }
}

variable "resource_group_name" {
  description = "Resource group the identity lives in. Contributor there can add credentials to it."
  type        = string
}

variable "location" {
  description = "Azure region for the identity."
  type        = string
}

variable "oidc_issuer_url" {
  description = "The cluster's OIDC issuer (the root module's oidc_issuer_url output). Changes when the cluster is rebuilt, so keep this module in the same configuration as the cluster."
  type        = string
  sensitive   = true

  validation {
    condition     = startswith(var.oidc_issuer_url, "https://")
    error_message = "oidc_issuer_url must start with https://."
  }
}

variable "service_accounts" {
  description = "Kubernetes service accounts that may act as this identity: one federated credential each, subject system:serviceaccount:<namespace>:<name>."
  type = list(object({
    namespace = string
    name      = string
  }))

  # Entra allows at most 20 federated credentials per identity.
  validation {
    condition     = length(var.service_accounts) >= 1 && length(var.service_accounts) <= 20
    error_message = "service_accounts needs 1-20 entries (Entra's limit per identity)."
  }

  # Namespace: a DNS label. Service account name: a DNS subdomain.
  validation {
    condition = alltrue([
      for sa in var.service_accounts :
      can(regex("^[a-z0-9]([-a-z0-9]{0,61}[a-z0-9])?$", sa.namespace)) && can(regex("^[a-z0-9]([-a-z0-9.]{0,251}[a-z0-9])?$", sa.name))
    ])
    error_message = "Each namespace must be a DNS label (lowercase letters, digits, '-', at most 63) and each name a DNS subdomain (also '.', at most 253)."
  }

  validation {
    condition     = length(distinct([for sa in var.service_accounts : "${sa.namespace}/${sa.name}"])) == length(var.service_accounts)
    error_message = "service_accounts has a duplicate namespace and name pair."
  }

  # The credential name is "<namespace>-<name>" with '.' as '-': it must stay unique
  # and within Entra's 120 characters.
  validation {
    condition = alltrue([
      for sa in var.service_accounts : length("${sa.namespace}-${sa.name}") <= 120
      ]) && length(distinct([
        for sa in var.service_accounts : replace("${sa.namespace}-${sa.name}", ".", "-")
    ])) == length(var.service_accounts)
    error_message = "Each \"<namespace>-<name>\" (with '.' as '-') must be unique and at most 120 characters: it names the federated credential."
  }
}

variable "audience" {
  description = "The token audience Entra expects for workload identity."
  type        = string
  default     = "api://AzureADTokenExchange"
  nullable    = false
}

variable "tags" {
  description = "Tags for the identity."
  type        = map(string)
  default     = {}
  nullable    = false
}
