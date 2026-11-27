variable "name" {
  description = "The data collection rule's name."
  type        = string
}

variable "resource_group_name" {
  description = "Resource group for the rule."
  type        = string
}

variable "location" {
  description = "Azure region for the rule. Must be the workspace's region."
  type        = string
}

variable "log_analytics_workspace_id" {
  description = "The workspace the rule filters for. Build it from names when the workspace is in the same configuration (see main.tf)."
  type        = string

  validation {
    condition     = can(regex("(?i)^/subscriptions/[^/]+/resourceGroups/[^/]+/providers/Microsoft\\.OperationalInsights/workspaces/[^/]+$", var.log_analytics_workspace_id))
    error_message = "log_analytics_workspace_id must be a Log Analytics workspace resource ID."
  }
}

variable "platform_users" {
  description = "AKS's own control-plane clients. With non-service-account system:* users and kube-system service accounts, they are \"the platform\" the filter trims."
  type        = list(string)
  default     = ["aksService", "masterclient"]
  nullable    = false

  # Each name is written into the query inside double quotes, so quotes and other
  # punctuation are refused.
  validation {
    condition     = alltrue([for u in var.platform_users : can(regex("^[A-Za-z0-9:._@-]+$", u))])
    error_message = "Each platform_users entry may contain only letters, digits and : . _ @ -."
  }
}

variable "tags" {
  description = "Tags for the rule."
  type        = map(string)
  default     = {}
  nullable    = false
}
