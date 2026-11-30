output "get_credentials" {
  description = "Sign in with Entra; there is no admin kubeconfig."
  value       = "az aks get-credentials -g ${azurerm_resource_group.this.name} -n ${module.aks.name}"
}

output "workspace_customer_id" {
  description = "The workspace's ID for az monitor log-analytics query -w. Prints only with -raw."
  value       = azurerm_log_analytics_workspace.this.workspace_id
  sensitive   = true
}
