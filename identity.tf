# The identity the cluster acts as in Azure: yours (recommended), or one created here.

# Created only when no identity is passed. It lives in resource_group_name: anyone
# with Contributor there can add a federated credential to it and act as it.
resource "azurerm_user_assigned_identity" "cluster" {
  count = local.create_cluster_identity ? 1 : 0

  name                = "id-${var.name}"
  resource_group_name = var.resource_group_name
  location            = var.location
  tags                = var.tags
}

# A passed identity is read, never changed, so its principal ID can be output.
# Resource ID shape: /subscriptions/<s>/resourceGroups/<rg>/providers/
# Microsoft.ManagedIdentity/userAssignedIdentities/<name> (index 4 and 8).
data "azurerm_user_assigned_identity" "passed" {
  count = local.create_cluster_identity ? 0 : 1

  name                = split("/", var.cluster_identity.id)[8]
  resource_group_name = split("/", var.cluster_identity.id)[4]
}

# The created identity's one grant: a role on the node subnet, so AKS can read it and
# place nodes in it. Network Contributor is what Microsoft documents; a narrower
# custom role (subnets/read + subnets/join/action) can be passed instead.
#
# A passed identity gets nothing from the module: its rights are the caller's.
#
# The count is a nested condition, not "a && b": when an identity is passed, the
# subnet ID is never read, so a subnet created in the same configuration doesn't
# make the count unknown. When the module creates the identity, the subnet ID must
# be known at plan time.
resource "azurerm_role_assignment" "cluster_subnet" {
  count = local.create_cluster_identity ? (var.vnet_subnet_id != null ? 1 : 0) : 0

  scope                = var.vnet_subnet_id
  role_definition_name = startswith(var.cluster_identity_subnet_role, "/") ? null : var.cluster_identity_subnet_role
  role_definition_id   = startswith(var.cluster_identity_subnet_role, "/") ? var.cluster_identity_subnet_role : null
  principal_id         = azurerm_user_assigned_identity.cluster[0].principal_id
  principal_type       = "ServicePrincipal"
  description          = "AKS cluster identity for ${var.name}: read and join the node subnet."
}

# The same grant on the pod subnet, when one is passed (ADR 004): AKS hands out pod
# addresses from it. Same role, same nested count, same plan-time rule for the ID.
resource "azurerm_role_assignment" "cluster_pod_subnet" {
  count = local.create_cluster_identity ? (var.pod_subnet_id != null ? 1 : 0) : 0

  scope                = var.pod_subnet_id
  role_definition_name = startswith(var.cluster_identity_subnet_role, "/") ? null : var.cluster_identity_subnet_role
  role_definition_id   = startswith(var.cluster_identity_subnet_role, "/") ? var.cluster_identity_subnet_role : null
  principal_id         = azurerm_user_assigned_identity.cluster[0].principal_id
  principal_type       = "ServicePrincipal"
  description          = "AKS cluster identity for ${var.name}: read and join the pod subnet."
}
