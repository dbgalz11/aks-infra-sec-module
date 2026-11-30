# Who can use the cluster. Off unless groups are passed: with none, nobody can sign
# in until someone holds an Azure RBAC data role on the cluster (Owner alone is
# refused by the webhook).
#
# Each group gets Azure Kubernetes Service RBAC Cluster Admin at cluster scope:
# judged by the Azure RBAC webhook on every request, visible on the cluster's IAM
# page, recorded in the Activity Log. The role includes listClusterUserCredential, so
# members can run az aks get-credentials without another role.
#
# Keyed by the caller's label, so a group ID never becomes part of the address. When
# the caller marks the whole map sensitive, its labels are sensitive too, and
# for_each refuses them. nonsensitive() reveals the labels only; the IDs are looked
# up from the map and stay sensitive.
resource "azurerm_role_assignment" "cluster_admins" {
  for_each = nonsensitive(toset(keys(var.cluster_admin_groups)))

  scope                = azurerm_kubernetes_cluster.this.id
  role_definition_name = "Azure Kubernetes Service RBAC Cluster Admin"
  principal_id         = var.cluster_admin_groups[each.key]
  principal_type       = "Group"
  description          = "Cluster admins (${each.key}) for ${var.name}, through Azure RBAC."
}
