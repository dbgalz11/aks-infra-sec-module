output "get_credentials" {
  description = "Sign in with Entra; there is no admin kubeconfig. kubectl needs the way in (bastion_enabled) to reach the private API server."
  value       = "az aks get-credentials -g ${azurerm_resource_group.this.name} -n ${module.aks.name}"
}

output "private_fqdn" {
  description = "The private API server's name. It resolves only on networks linked to the private DNS zone."
  value       = module.aks.private_fqdn
}

output "bastion_id" {
  description = "The Bastion's resource ID for az aks bastion, or null when bastion_enabled is false."
  value       = one(azurerm_bastion_host.this[*].id)
}
