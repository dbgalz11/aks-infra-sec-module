variable "location" {
  description = "Azure region; the hub's region."
  type        = string
  default     = "eastus2"
}

variable "kubernetes_version" {
  description = "A supported minor, for example 1.36 (az aks get-versions -l <region>)."
  type        = string
}

variable "admin_ip_ranges" {
  description = "Ranges people reach the API server from."
  type        = list(string)
  sensitive   = true
}

variable "firewall_private_ip" {
  description = "The hub firewall's private IP: the next hop for 0.0.0.0/0."
  type        = string
}

variable "firewall_public_ip" {
  description = "The hub firewall's public IP: nodes reach the API server from it."
  type        = string
  sensitive   = true
}

variable "log_analytics_workspace_id" {
  description = "The platform's Log Analytics workspace, with modules/workspace-audit-filter attached."
  type        = string
}

variable "action_group_id" {
  description = "The platform's action group for security alerts."
  type        = string
}

variable "cluster_admin_groups" {
  description = "Entra groups that may administer the cluster, as label => object ID."
  type        = map(string)
  default     = {}
  sensitive   = true
}

variable "tags" {
  description = "Tags for the cluster and its node pool."
  type        = map(string)
  default     = {}
}
