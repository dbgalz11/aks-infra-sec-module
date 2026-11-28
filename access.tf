# Who can use the cluster. Off unless groups are passed: with none, nobody can sign
# in until someone holds an Azure RBAC data role on the cluster (Owner alone is
# refused by the webhook).
#
# Each group gets Azure Kubernetes Service RBAC Cluster Admin at cluster scope:
# judged by the Azure RBAC webhook on every request, visible on the cluster's IAM
# page, recorded in the Activity Log. The role includes listClusterUserCredential, so
# members can run az aks get-credentials without another role.
#
# Keyed by the caller's label, so a sensitive group ID never becomes part of the
# address (variables.tf).
resource "azurerm_role_assignment" "cluster_admins" {
  for_each = var.cluster_admin_groups

  scope                = azurerm_kubernetes_cluster.this.id
  role_definition_name = "Azure Kubernetes Service RBAC Cluster Admin"
  principal_id         = each.value
  principal_type       = "Group"
  description          = "Cluster admins (${each.key}) for ${var.name}, through Azure RBAC."
}
