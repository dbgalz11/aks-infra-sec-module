# One user-assigned identity that pods in the named service accounts act as, through
# workload identity. No role assignments: only the caller knows what it should reach.
#
#   pod (service account app/api)
#     -> token signed by the cluster's OIDC issuer, subject system:serviceaccount:app:api
#     -> Entra checks issuer + subject + audience against a federated credential here
#     -> Entra token for this identity
#
# All three must match exactly, so another service account, or the same names on
# another cluster, get nothing.

terraform {
  required_version = ">= 1.9"

  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = ">= 5.13, < 6.0"
    }
  }
}

locals {
  # Keyed by "<namespace>/<name>": '/' can't appear in either, so keys never collide.
  service_accounts = { for sa in var.service_accounts : "${sa.namespace}/${sa.name}" => sa }
}

# Lives in resource_group_name: anyone with Contributor there can add a federated
# credential to it and act as it.
resource "azurerm_user_assigned_identity" "this" {
  name                = var.name
  resource_group_name = var.resource_group_name
  location            = var.location
  tags                = var.tags
}

resource "azurerm_federated_identity_credential" "this" {
  for_each = local.service_accounts

  # Credential names allow letters, digits, '-' and '_' (variables.tf checks the result).
  name                      = replace("${each.value.namespace}-${each.value.name}", ".", "-")
  user_assigned_identity_id = azurerm_user_assigned_identity.this.id
  issuer                    = var.oidc_issuer_url
  subject                   = "system:serviceaccount:${each.value.namespace}:${each.value.name}"
  audience                  = [var.audience]
}
