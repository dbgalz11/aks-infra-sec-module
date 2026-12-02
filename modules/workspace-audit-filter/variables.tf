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
  description = "The workspace the rule filters for. It must already exist. If it's in the same configuration, build the ID from names and use two applies (see main.tf)."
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

variable "destroy_wait_seconds" {
  description = "Seconds Terraform waits on destroy, after the workspace or its link is gone and before it deletes the rule. Without a wait, Azure refused the rule's DELETE (409, \"modified before operation completed\") in 5 of 10 test destroys. 0 turns it off."
  type        = number
  default     = 120
  nullable    = false

  validation {
    condition     = var.destroy_wait_seconds >= 0 && var.destroy_wait_seconds <= 1800 && floor(var.destroy_wait_seconds) == var.destroy_wait_seconds
    error_message = "destroy_wait_seconds must be a whole number from 0 to 1800."
  }
}

variable "tags" {
  description = "Tags for the rule."
  type        = map(string)
  default     = {}
  nullable    = false
}
