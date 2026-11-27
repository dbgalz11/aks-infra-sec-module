output "get_credentials" {
  description = "Sign in with Entra; there is no admin kubeconfig."
  value       = "az aks get-credentials -g ${azurerm_resource_group.this.name} -n ${module.aks.name}"
}

output "app_identity_client_id" {
  description = "For the app/reader service account's azure.workload.identity/client-id annotation."
  value       = module.app_identity.client_id
  sensitive   = true
}
