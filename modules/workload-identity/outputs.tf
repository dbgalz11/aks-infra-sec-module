output "id" {
  description = "The identity's resource ID."
  value       = azurerm_user_assigned_identity.this.id
}

output "principal_id" {
  description = "The identity's object ID: grant roles to this, the narrowest role on the narrowest scope."
  value       = azurerm_user_assigned_identity.this.principal_id
}

output "client_id" {
  description = "Goes in the service account's azure.workload.identity/client-id annotation."
  value       = azurerm_user_assigned_identity.this.client_id
  sensitive   = true
}

output "federated_credential_ids" {
  description = "\"<namespace>/<name>\" to federated credential ID."
  value       = { for k, c in azurerm_federated_identity_credential.this : k => c.id }
}
