variable "location" {
  description = "Azure region."
  type        = string
  default     = "eastus2"
}

variable "kubernetes_version" {
  description = "A supported minor, for example 1.36 (az aks get-versions -l <region>)."
  type        = string
}

variable "authorized_ip_ranges" {
  description = "Your public IP as a /32. AKS adds the cluster's own outbound IP itself."
  type        = list(string)
  sensitive   = true
}

variable "cluster_admin_groups" {
  description = "Entra groups that may administer the cluster, as label => object ID. Include one you're in."
  type        = map(string)
  sensitive   = true

  validation {
    condition     = length(var.cluster_admin_groups) > 0
    error_message = "cluster_admin_groups needs at least one group: every check after the first apply signs in with it."
  }
}

variable "alert_email" {
  description = "Where the test alerts go."
  type        = string
  sensitive   = true
}

variable "audit_filter_enabled" {
  description = "false on the first apply (measure the raw log volume), true on the second (measure the filtered volume)."
  type        = bool
}

variable "tags" {
  description = "Tags for everything in the test. AKS copies the cluster's tags to the node resource group."
  type        = map(string)
  default     = {}
}
