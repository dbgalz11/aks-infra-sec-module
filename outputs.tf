# No kube_config or kube_admin_config output, on purpose: local accounts are off, so
# there's no admin credential to give, and a kubeconfig in outputs ends up in the
# caller's state and logs. People run az aks get-credentials and sign in with Entra.

locals {
  # Computed blocks, read with one() so an empty block gives null instead of an
  # index error (AKS always fills them; a plan before creation may not).
  kubelet_identity = one(azurerm_kubernetes_cluster.this.kubelet_identity)
  key_vault_secrets_provider_identity = one(flatten([
    for k in azurerm_kubernetes_cluster.this.key_vault_secrets_provider : k.secret_identity
  ]))
}

output "id" {
  description = "Cluster resource ID."
  value       = azurerm_kubernetes_cluster.this.id
}

output "name" {
  description = "Cluster name."
  value       = azurerm_kubernetes_cluster.this.name
}

output "fqdn" {
  description = "The public API server's name. It accepts direct connections only from the authorized IP ranges, which don't limit run command (run_command_enabled). Empty for a private cluster, which has no public name."
  value       = azurerm_kubernetes_cluster.this.fqdn
}

output "private_fqdn" {
  description = "The private API server's name, or null for a public cluster. It resolves only through the private DNS zone, on networks linked to it."
  value       = var.private_cluster == null ? null : azurerm_kubernetes_cluster.this.private_fqdn
}

output "node_resource_group" {
  description = "The resource group AKS created for the nodes, and owns."
  value       = azurerm_kubernetes_cluster.this.node_resource_group
}

output "oidc_issuer_url" {
  description = "The cluster's OIDC issuer, for modules/workload-identity. Contains the tenant ID."
  value       = azurerm_kubernetes_cluster.this.oidc_issuer_url
  sensitive   = true
}

output "kubelet_identity" {
  description = "The kubelet identity (object_id, client_id), for grants like AcrPull. Any pod that reaches IMDS gets its token: apply manifests/ to close that."
  value = local.kubelet_identity == null ? null : {
    object_id = local.kubelet_identity.object_id
    client_id = local.kubelet_identity.client_id
  }
}

output "cluster_identity" {
  description = "The identity the cluster acts as (id, principal_id), passed or created."
  value = {
    id           = local.cluster_identity_id
    principal_id = local.create_cluster_identity ? azurerm_user_assigned_identity.cluster[0].principal_id : data.azurerm_user_assigned_identity.passed[0].principal_id
  }
}

output "key_vault_secrets_provider_identity" {
  description = "The Key Vault add-on's node identity (object_id, client_id), or null when off. Shown so you can confirm it holds no role: workloads use workload identity."
  value = local.key_vault_secrets_provider_identity == null ? null : {
    object_id = local.key_vault_secrets_provider_identity.object_id
    client_id = local.key_vault_secrets_provider_identity.client_id
  }
}

output "diagnostic_setting_id" {
  description = "The control plane diagnostic setting's ID, or null when off."
  value       = one(azurerm_monitor_diagnostic_setting.cluster[*].id)
}

output "security_alert_ids" {
  description = "Alert key (pod-exec, rbac-change) to resource ID. Empty when off."
  value       = { for k, a in azurerm_monitor_scheduled_query_rules_alert_v2.security : k => a.id }
}
