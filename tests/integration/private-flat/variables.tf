variable "location" {
  description = "Azure region."
  type        = string
  default     = "eastus2"
}

variable "kubernetes_version" {
  description = "A supported minor, for example 1.36 (az aks get-versions -l <region>)."
  type        = string
}

variable "cluster_admin_groups" {
  description = "Entra groups that may administer the cluster, as label => object ID. Include one you're in."
  type        = map(string)
  sensitive   = true

  validation {
    condition     = length(var.cluster_admin_groups) > 0
    error_message = "cluster_admin_groups needs at least one group: every check after the apply signs in with it."
  }
}

variable "identity_vnet_role" {
  description = "The role the cluster's identity gets on the VNet, for the private DNS zone link. Network Contributor is what Microsoft documents; pass a narrower role (name or definition ID) to test whether it's enough (not tested yet)."
  type        = string
  default     = "Network Contributor"
}

variable "bastion_enabled" {
  description = "Create Azure Bastion (Standard, tunneling on) as the test's way to reach the private API server. Costs while it exists."
  type        = bool
  default     = false
}

variable "tags" {
  description = "Tags for everything in the test. AKS copies the cluster's tags to the node resource group."
  type        = map(string)
  default     = {}
}
