# Inputs, in the order docs/interface.md lists them. Each validation runs at plan
# time, so a bad value fails before anything in Azure changes.

# ---------------------------------------------------------------- required

variable "name" {
  description = "Cluster name. 1-63 characters: letters, digits, '-' and '_', starting and ending with a letter or digit."
  type        = string

  validation {
    condition     = can(regex("^[a-zA-Z0-9]([a-zA-Z0-9_-]{0,61}[a-zA-Z0-9])?$", var.name))
    error_message = "name must be 1-63 characters of letters, digits, '-' and '_', and start and end with a letter or digit."
  }
}

variable "resource_group_name" {
  description = "Existing resource group the cluster (and any identity the module creates) goes in. The module creates no resource group."
  type        = string
}

variable "location" {
  description = "Azure region for the cluster and everything the module creates."
  type        = string
}

variable "kubernetes_version" {
  description = "Kubernetes version: a minor (1.36) or a patch (1.36.5). Pin the minor; changing it is an upgrade, one minor at a time."
  type        = string

  validation {
    condition     = can(regex("^1\\.[0-9]+(\\.[0-9]+)?$", var.kubernetes_version))
    error_message = "kubernetes_version must look like 1.36 or 1.36.5."
  }
}

# ---------------------------------------------------------------- API server access
# Exactly one of these: authorized ranges (public API server) or private_cluster.

variable "api_server_authorized_ip_ranges" {
  description = "CIDR ranges that can connect directly to the public API server. Required (at least one, no /0) unless private_cluster is set, and refused when it is. They don't limit run command (run_command_enabled). With userDefinedRouting, include the firewall's public IP."
  type        = list(string)
  default     = null
  # Plans print "(sensitive value)" instead of the caller's own IP addresses.
  sensitive = true

  # Public cluster: AKS reads an empty list as "no restriction", so empty (or no list)
  # is refused rather than allowed to open the API server to everyone.
  validation {
    condition     = var.private_cluster != null || (var.api_server_authorized_ip_ranges == null ? 0 : length(var.api_server_authorized_ip_ranges)) > 0
    error_message = "api_server_authorized_ip_ranges needs at least one range: an empty list leaves the public API server open to the internet. (Or set private_cluster for a private API server.)"
  }

  # Private cluster: the ranges only apply to a public API server, so passing them
  # would look like protection and do nothing.
  validation {
    condition     = var.private_cluster == null || (var.api_server_authorized_ip_ranges == null ? 0 : length(var.api_server_authorized_ip_ranges)) == 0
    error_message = "api_server_authorized_ip_ranges can't be used with private_cluster: authorized ranges only apply to a public API server. Remove them."
  }

  validation {
    condition = var.api_server_authorized_ip_ranges == null ? true : alltrue([
      for r in var.api_server_authorized_ip_ranges : can(cidrhost(r, 0)) && !endswith(r, "/0")
    ])
    error_message = "Each authorized range must be a CIDR with a prefix (for example 203.0.113.10/32), and none may be /0."
  }
}

# An object, so "private or not" is a plain null check, and the zone can default.
variable "private_cluster" {
  description = "Make the API server private: a private endpoint in the node subnet, no public endpoint and no public DNS name. { private_dns_zone_id = \"System\" } (AKS's own zone) or your own privatelink.<region>.azmk8s.io zone's ID. Needs vnet_subnet_id and cluster_identity, and no authorized ranges. Null keeps a public API server. Create-time only."
  type = object({
    private_dns_zone_id = optional(string, "System")
  })
  default = null

  # "None" is refused: AKS needs the public name for it, and the module always turns
  # the public name off.
  validation {
    condition = var.private_cluster == null ? true : (
      var.private_cluster.private_dns_zone_id == "System" ||
      can(regex("(?i)^/subscriptions/[^/]+/resourceGroups/[^/]+/providers/Microsoft\\.Network/privateDnsZones/([a-z0-9-]{1,32}\\.)?privatelink\\.[a-z0-9]+\\.azmk8s\\.io$", var.private_cluster.private_dns_zone_id))
    )
    error_message = "private_cluster.private_dns_zone_id must be \"System\" or the resource ID of a private DNS zone named privatelink.<region>.azmk8s.io (or <subzone>.privatelink.<region>.azmk8s.io). \"None\" isn't allowed: it needs a public DNS name."
  }

  # Cross-input (Terraform 1.9): "your own network" is a VNet you can connect to.
  validation {
    condition     = var.private_cluster == null || var.vnet_subnet_id != null
    error_message = "private_cluster needs vnet_subnet_id: the private endpoint goes in your node subnet, in a VNet your network can reach. The AKS-managed VNet isn't one."
  }

  # The identity needs rights on the whole VNet (the zone link) and on your own zone.
  # The module grants roles on subnets only, so the caller grants these.
  validation {
    condition     = var.private_cluster == null || var.cluster_identity != null
    error_message = "private_cluster needs cluster_identity: AKS links the private DNS zone to your VNet, which needs virtualNetworks/join/action on the VNet (and Private DNS Zone Contributor on your own zone). The module doesn't grant roles beyond a subnet, so pass an identity that already has them."
  }
}

# ---------------------------------------------------------------- cluster

variable "dns_prefix" {
  description = "DNS prefix for the API server's name. Defaults to the name ('_' becomes '-', cut to 54 characters). Create-time only."
  type        = string
  default     = null

  validation {
    condition     = var.dns_prefix == null ? true : can(regex("^[a-zA-Z0-9]([a-zA-Z0-9-]{0,52}[a-zA-Z0-9])?$", var.dns_prefix))
    error_message = "dns_prefix must be 1-54 characters of letters, digits and '-', and start and end with a letter or digit."
  }
}

variable "run_command_enabled" {
  description = "Allow az aks command invoke, which runs kubectl and helm in the cluster through the Azure API. api_server_authorized_ip_ranges doesn't limit it. Off by default; Azure's own default is on."
  type        = bool
  default     = false
  # Null means the default (off), never Azure's default (on).
  nullable = false
}

variable "sku_tier" {
  description = "Control plane tier: Free (no SLA), Standard (uptime SLA, recommended for production) or Premium."
  type        = string
  default     = "Free"

  validation {
    condition     = contains(["Free", "Standard", "Premium"], var.sku_tier)
    error_message = "sku_tier must be Free, Standard or Premium."
  }
}

variable "node_resource_group_name" {
  description = "Name of the resource group AKS creates for nodes. Defaults to AKS's MC_... name. Create-time only."
  type        = string
  default     = null
}

variable "tags" {
  description = "Tags for the cluster, its node pool (cluster tags don't reach node pools) and everything else the module creates."
  type        = map(string)
  default     = {}
  nullable    = false
}

variable "automatic_upgrade_channel" {
  description = "Kubernetes version upgrade channel: null (off), patch, stable, rapid or node-image."
  type        = string
  default     = null

  validation {
    condition     = var.automatic_upgrade_channel == null ? true : contains(["patch", "stable", "rapid", "node-image"], var.automatic_upgrade_channel)
    error_message = "automatic_upgrade_channel must be null, patch, stable, rapid or node-image."
  }
}

variable "node_os_upgrade_channel" {
  description = "Node OS update channel: None, Unmanaged, SecurityPatch or NodeImage."
  type        = string
  default     = "NodeImage"

  validation {
    condition     = contains(["None", "Unmanaged", "SecurityPatch", "NodeImage"], var.node_os_upgrade_channel)
    error_message = "node_os_upgrade_channel must be None, Unmanaged, SecurityPatch or NodeImage."
  }
}

# ---------------------------------------------------------------- node pool

variable "default_node_pool" {
  description = "The system node pool. Every field is optional; see docs/interface.md for why each default is what it is."
  type = object({
    name            = optional(string, "system")
    vm_size         = optional(string, "Standard_D2as_v6")
    node_count      = optional(number, 1)
    os_disk_type    = optional(string, "Managed")
    os_disk_size_gb = optional(number, 64)
    max_pods        = optional(number, 110)
    zones           = optional(list(string), [])
    max_surge       = optional(string, "10%")
  })
  default  = {}
  nullable = false

  validation {
    # "tmp" is the name AKS uses for the temporary pool during a rotation.
    condition     = can(regex("^[a-z][a-z0-9]{0,11}$", var.default_node_pool.name)) && var.default_node_pool.name != "tmp"
    error_message = "default_node_pool.name must be a lowercase letter followed by up to 11 lowercase letters or digits, and not 'tmp'."
  }

  validation {
    condition     = var.default_node_pool.node_count >= 1
    error_message = "default_node_pool.node_count must be at least 1."
  }

  validation {
    condition     = contains(["Managed", "Ephemeral"], var.default_node_pool.os_disk_type)
    error_message = "default_node_pool.os_disk_type must be Managed or Ephemeral."
  }

  validation {
    condition     = var.default_node_pool.os_disk_size_gb >= 30 && var.default_node_pool.os_disk_size_gb <= 2048
    error_message = "default_node_pool.os_disk_size_gb must be between 30 and 2048."
  }
}

# ---------------------------------------------------------------- network

variable "vnet_subnet_id" {
  description = "Subnet for the nodes. Null lets AKS create and manage a VNet. With overlay the subnet holds only node addresses; with private_cluster it also holds the API server's private endpoint."
  type        = string
  default     = null

  validation {
    condition     = var.vnet_subnet_id == null ? true : can(regex("(?i)^/subscriptions/[^/]+/resourceGroups/[^/]+/providers/Microsoft\\.Network/virtualNetworks/[^/]+/subnets/[^/]+$", var.vnet_subnet_id))
    error_message = "vnet_subnet_id must be a subnet resource ID (/subscriptions/.../virtualNetworks/<vnet>/subnets/<subnet>)."
  }
}

variable "pod_subnet_id" {
  description = "Subnet for pod addresses (Azure CNI Pod Subnet, dynamic IP allocation): pods get VNet addresses, so firewalls and NSGs can see which pod connected. Null keeps overlay. Needs vnet_subnet_id, in the same VNet, and a different subnet. network.pod_cidr isn't used. Create-time only."
  type        = string
  default     = null

  validation {
    condition     = var.pod_subnet_id == null ? true : can(regex("(?i)^/subscriptions/[^/]+/resourceGroups/[^/]+/providers/Microsoft\\.Network/virtualNetworks/[^/]+/subnets/[^/]+$", var.pod_subnet_id))
    error_message = "pod_subnet_id must be a subnet resource ID (/subscriptions/.../virtualNetworks/<vnet>/subnets/<subnet>)."
  }

  # Cross-input (Terraform 1.9): the pod subnet must sit beside your node subnet.
  validation {
    condition     = var.pod_subnet_id == null || var.vnet_subnet_id != null
    error_message = "pod_subnet_id needs vnet_subnet_id: the pod subnet must be in the same VNet as your node subnet."
  }

  validation {
    condition     = var.pod_subnet_id == null || var.vnet_subnet_id == null ? true : lower(var.pod_subnet_id) != lower(var.vnet_subnet_id)
    error_message = "pod_subnet_id must be a different subnet from vnet_subnet_id."
  }

  # Everything before "/subnets/" is the VNet's ID. When either ID isn't known at plan
  # time, Terraform checks this at apply instead.
  validation {
    condition     = var.pod_subnet_id == null || var.vnet_subnet_id == null ? true : lower(split("/subnets/", var.pod_subnet_id)[0]) == lower(split("/subnets/", var.vnet_subnet_id)[0])
    error_message = "pod_subnet_id must be in the same VNet as vnet_subnet_id."
  }
}

variable "network" {
  description = "Pod and service address ranges (AKS's defaults, written out). Change them if they overlap a network the cluster must reach. Create-time only."
  type = object({
    pod_cidr       = optional(string, "10.244.0.0/16")
    service_cidr   = optional(string, "10.0.0.0/16")
    dns_service_ip = optional(string, "10.0.0.10")
  })
  default  = {}
  nullable = false

  validation {
    condition     = can(cidrhost(var.network.pod_cidr, 0)) && can(cidrhost(var.network.service_cidr, 0))
    error_message = "network.pod_cidr and network.service_cidr must be valid CIDR ranges."
  }

  # cidrsubnet(x, 0, 0) returns the network address of x, so the two sides match
  # only when the DNS IP falls inside the service range.
  validation {
    condition = can(cidrhost(var.network.service_cidr, 0)) ? (
      try(
        cidrsubnet("${var.network.dns_service_ip}/${split("/", var.network.service_cidr)[1]}", 0, 0) == cidrsubnet(var.network.service_cidr, 0, 0),
        false
      )
    ) : false
    error_message = "network.dns_service_ip must be an address inside network.service_cidr."
  }
}

variable "outbound_type" {
  description = "How nodes reach the internet: loadBalancer (AKS adds a public IP) or userDefinedRouting (the subnet's route table, usually to a firewall)."
  type        = string
  default     = "loadBalancer"

  validation {
    condition     = contains(["loadBalancer", "userDefinedRouting"], var.outbound_type)
    error_message = "outbound_type must be loadBalancer or userDefinedRouting."
  }

  # Cross-input (Terraform 1.9): without your own subnet there's no route table to follow.
  validation {
    condition     = var.outbound_type != "userDefinedRouting" || var.vnet_subnet_id != null
    error_message = "outbound_type = userDefinedRouting needs vnet_subnet_id: egress follows that subnet's route table."
  }
}

# ---------------------------------------------------------------- identity

# An object, not a plain ID: whether the module creates an identity is decided at plan
# time, by asking if this is null. The ID of an identity created in the same
# configuration isn't known then, so a plain ID couldn't answer that. The object can:
# it isn't null, even while the ID inside it is unknown.
variable "cluster_identity" {
  description = "Recommended: your own user-assigned identity for the cluster, as { id = \"<resource ID>\" }, with its subnet rights already in place. It can be created in the same configuration. Null makes the module create one."
  type        = object({ id = string })
  default     = null

  # A null id inside the object is refused too, not read as "create one".
  validation {
    condition     = var.cluster_identity == null ? true : can(regex("(?i)^/subscriptions/[^/]+/resourceGroups/[^/]+/providers/Microsoft\\.ManagedIdentity/userAssignedIdentities/[^/]+$", var.cluster_identity.id))
    error_message = "cluster_identity.id must be a user-assigned identity resource ID."
  }
}

variable "cluster_identity_subnet_role" {
  description = "Role the module grants its own identity on vnet_subnet_id, and on pod_subnet_id when passed (only when it creates the identity). A built-in role name, or a role definition ID starting with '/'."
  type        = string
  default     = "Network Contributor"
  nullable    = false

  validation {
    condition     = length(trimspace(var.cluster_identity_subnet_role)) > 0
    error_message = "cluster_identity_subnet_role must be a role name or a role definition ID."
  }
}

# ---------------------------------------------------------------- add-ons, logs, alerts, access

variable "key_vault_secrets_provider" {
  description = "Key Vault secrets provider (CSI driver). On by default, rotation every 2 minutes. Set enabled = false to switch it off."
  type = object({
    enabled                  = optional(bool, true)
    secret_rotation_enabled  = optional(bool, true)
    secret_rotation_interval = optional(string, "2m")
  })
  default  = {}
  nullable = false

  validation {
    condition     = can(regex("^[0-9]+[sm]$", var.key_vault_secrets_provider.secret_rotation_interval))
    error_message = "key_vault_secrets_provider.secret_rotation_interval must look like 2m or 120s."
  }
}

variable "diagnostic_settings" {
  description = "Send control plane logs to a Log Analytics workspace. Null sends nothing. kube-audit is refused (it logs every read). Put modules/workspace-audit-filter on the workspace first."
  type = object({
    log_analytics_workspace_id = string
    name                       = optional(string, "aks-control-plane")
    categories                 = optional(list(string), ["kube-audit-admin", "guard"])
  })
  default = null

  validation {
    condition     = var.diagnostic_settings == null ? true : can(regex("(?i)^/subscriptions/[^/]+/resourceGroups/[^/]+/providers/Microsoft\\.OperationalInsights/workspaces/[^/]+$", var.diagnostic_settings.log_analytics_workspace_id))
    error_message = "diagnostic_settings.log_analytics_workspace_id must be a Log Analytics workspace resource ID."
  }

  validation {
    condition     = var.diagnostic_settings == null ? true : length(var.diagnostic_settings.categories) > 0
    error_message = "diagnostic_settings.categories can't be empty."
  }

  validation {
    condition     = var.diagnostic_settings == null ? true : !contains(var.diagnostic_settings.categories, "kube-audit")
    error_message = "kube-audit logs every read and is the expensive category; the module refuses it. kube-audit-admin records changes (not a normal kubectl exec: docs/interface.md). Add your own diagnostic setting if you truly need reads."
  }
}

variable "security_alerts" {
  description = "Two log search alerts to an action group: pod exec/attach/port-forward over SPDY only (not normal kubectl 1.31+ sessions, see docs/interface.md), and RBAC changes. Null creates none. Needs diagnostic_settings with kube-audit-admin."
  type = object({
    action_group_id      = string
    evaluation_frequency = optional(string, "PT15M")
    window_duration      = optional(string, "PT30M")
    mute_duration        = optional(string, "PT30M")
  })
  default = null

  validation {
    condition     = var.security_alerts == null ? true : can(regex("(?i)^/subscriptions/[^/]+/resourceGroups/[^/]+/providers/Microsoft\\.Insights/actionGroups/[^/]+$", var.security_alerts.action_group_id))
    error_message = "security_alerts.action_group_id must be an action group resource ID."
  }

  validation {
    condition = var.security_alerts == null ? true : alltrue([
      for d in [var.security_alerts.evaluation_frequency, var.security_alerts.window_duration, var.security_alerts.mute_duration] :
      can(regex("^P(T[0-9]+[MH]|[0-9]+D)$", d))
    ])
    error_message = "security_alerts durations must be ISO 8601, for example PT15M, PT1H or P1D."
  }

  # Cross-input (Terraform 1.9): the alerts read AKSAuditAdmin, which only
  # kube-audit-admin fills. Without it they would watch an empty table.
  validation {
    condition = var.security_alerts == null ? true : (
      var.diagnostic_settings == null ? false : contains(var.diagnostic_settings.categories, "kube-audit-admin")
    )
    error_message = "security_alerts needs diagnostic_settings with the kube-audit-admin category: the alerts query AKSAuditAdmin."
  }
}

# A map, not a list of IDs: for_each keys end up in resource addresses, which every
# plan prints, so Terraform refuses to build them from a sensitive value. Keyed by a
# label you choose, the IDs can stay sensitive and stay out of addresses
# (cluster_admins["admins"], not cluster_admins["<object id>"]). Labels are always
# shown, even when the whole map is sensitive (access.tf), so keep secrets out of them.
variable "cluster_admin_groups" {
  description = "Entra groups that get Azure Kubernetes Service RBAC Cluster Admin on the cluster, as label => group object ID, for example { admins = \"<object id>\" }. Labels must be known at plan time and are always shown; the IDs, or the whole map, may be sensitive."
  type        = map(string)
  default     = {}
  nullable    = false

  validation {
    condition     = alltrue([for label in keys(var.cluster_admin_groups) : can(regex("^[a-zA-Z0-9_-]{1,64}$", label))])
    error_message = "Each cluster_admin_groups label must be 1-64 letters, digits, '-' or '_'."
  }

  validation {
    condition     = alltrue([for id in values(var.cluster_admin_groups) : can(regex("^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$", id))])
    error_message = "Each cluster_admin_groups value must be a GUID (an Entra group object ID)."
  }
}
