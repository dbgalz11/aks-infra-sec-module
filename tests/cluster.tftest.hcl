# The root module's promises, checked offline: a fake azurerm provider (no Azure, no
# credentials) and plan only (docs/adr/003-testing-strategy.md).
#
#   terraform init
#   terraform test

# override_during = plan makes the fake provider's generated values known at plan
# time (Terraform 1.11), so outputs can be checked without an apply.
mock_provider "azurerm" {
  override_during = plan

  mock_resource "azurerm_kubernetes_cluster" {
    defaults = {
      id              = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-example/providers/Microsoft.ContainerService/managedClusters/aks-example"
      oidc_issuer_url = "https://example.invalid/00000000-0000-0000-0000-000000000000/"
    }
  }

  # The fake provider still runs azurerm's input checks, so IDs that azurerm checks
  # for a GUID shape get all-zero GUIDs instead of random strings.
  mock_data "azurerm_client_config" {
    defaults = {
      tenant_id = "00000000-0000-0000-0000-000000000000"
    }
  }

  mock_resource "azurerm_user_assigned_identity" {
    defaults = {
      id           = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-example/providers/Microsoft.ManagedIdentity/userAssignedIdentities/id-aks-example"
      principal_id = "00000000-0000-0000-0000-000000000001"
      client_id    = "00000000-0000-0000-0000-000000000002"
    }
  }

  mock_data "azurerm_user_assigned_identity" {
    defaults = {
      principal_id = "00000000-0000-0000-0000-000000000003"
      client_id    = "00000000-0000-0000-0000-000000000004"
    }
  }
}

variables {
  name                = "aks-example"
  resource_group_name = "rg-example"
  location            = "eastus2"
  kubernetes_version  = "1.36"
  # 203.0.113.0/24 is a documentation range (RFC 5737).
  api_server_authorized_ip_ranges = ["203.0.113.10/32"]
}

# ---------------------------------------------------------------- always on

run "secure_by_default" {
  command = plan

  assert {
    condition     = azurerm_kubernetes_cluster.this.local_account_disabled == true
    error_message = "Local accounts must be off: no admin certificate."
  }

  assert {
    condition     = azurerm_kubernetes_cluster.this.role_based_access_control_enabled == true
    error_message = "Kubernetes RBAC must be on."
  }

  assert {
    condition     = azurerm_kubernetes_cluster.this.azure_active_directory_role_based_access_control[0].azure_rbac_enabled == true
    error_message = "Entra sign-in with Azure RBAC must be on."
  }

  assert {
    condition     = length(coalesce(azurerm_kubernetes_cluster.this.azure_active_directory_role_based_access_control[0].admin_group_object_ids, [])) == 0
    error_message = "admin_group_object_ids must never be set: it creates a hidden cluster-admin binding."
  }

  assert {
    condition     = azurerm_kubernetes_cluster.this.oidc_issuer_enabled && azurerm_kubernetes_cluster.this.workload_identity_enabled
    error_message = "The OIDC issuer and workload identity must be on."
  }

  assert {
    condition = (
      azurerm_kubernetes_cluster.this.network_profile[0].network_plugin == "azure" &&
      azurerm_kubernetes_cluster.this.network_profile[0].network_plugin_mode == "overlay" &&
      azurerm_kubernetes_cluster.this.network_profile[0].network_data_plane == "cilium" &&
      azurerm_kubernetes_cluster.this.network_profile[0].network_policy == "cilium"
    )
    error_message = "The network must be Azure CNI Overlay with the Cilium data plane and policy."
  }

  assert {
    condition     = azurerm_kubernetes_cluster.this.default_node_pool[0].temporary_name_for_rotation == "tmp"
    error_message = "temporary_name_for_rotation must be set."
  }

  assert {
    condition     = azurerm_kubernetes_cluster.this.identity[0].type == "UserAssigned"
    error_message = "The cluster identity must be user-assigned."
  }

  assert {
    condition     = nonsensitive(azurerm_kubernetes_cluster.this.api_server_access_profile[0].authorized_ip_ranges) == toset(["203.0.113.10/32"])
    error_message = "The authorized ranges must reach the API server profile."
  }

  assert {
    condition     = azurerm_kubernetes_cluster.this.run_command_enabled == false
    error_message = "Run command must be off by default: the authorized ranges don't limit it."
  }
}

run "run_command_null_stays_off" {
  command = plan

  variables {
    run_command_enabled = null
  }

  assert {
    condition     = azurerm_kubernetes_cluster.this.run_command_enabled == false
    error_message = "A null run_command_enabled must mean off, not azurerm's default (on)."
  }
}

run "run_command_can_be_turned_on" {
  command = plan

  variables {
    run_command_enabled = true
  }

  assert {
    condition     = azurerm_kubernetes_cluster.this.run_command_enabled == true
    error_message = "run_command_enabled = true must reach the cluster."
  }
}

# ---------------------------------------------------------------- defaults

run "defaults" {
  command = plan

  assert {
    condition     = azurerm_kubernetes_cluster.this.sku_tier == "Free"
    error_message = "The default tier must be Free."
  }

  assert {
    condition     = azurerm_kubernetes_cluster.this.dns_prefix == "aks-example"
    error_message = "dns_prefix must default to the name."
  }

  assert {
    condition     = azurerm_kubernetes_cluster.this.automatic_upgrade_channel == null && azurerm_kubernetes_cluster.this.node_os_upgrade_channel == "NodeImage"
    error_message = "Upgrades must be off by default, with NodeImage node OS updates."
  }

  assert {
    condition = (
      azurerm_kubernetes_cluster.this.default_node_pool[0].name == "system" &&
      azurerm_kubernetes_cluster.this.default_node_pool[0].vm_size == "Standard_D2as_v6" &&
      azurerm_kubernetes_cluster.this.default_node_pool[0].node_count == 1 &&
      azurerm_kubernetes_cluster.this.default_node_pool[0].os_disk_type == "Managed" &&
      azurerm_kubernetes_cluster.this.default_node_pool[0].os_disk_size_gb == 64 &&
      azurerm_kubernetes_cluster.this.default_node_pool[0].orchestrator_version == "1.36"
    )
    error_message = "The node pool defaults don't match docs/interface.md."
  }

  assert {
    condition = (
      azurerm_kubernetes_cluster.this.network_profile[0].outbound_type == "loadBalancer" &&
      azurerm_kubernetes_cluster.this.network_profile[0].pod_cidr == "10.244.0.0/16" &&
      azurerm_kubernetes_cluster.this.network_profile[0].service_cidr == "10.0.0.0/16" &&
      azurerm_kubernetes_cluster.this.network_profile[0].dns_service_ip == "10.0.0.10"
    )
    error_message = "The network defaults don't match docs/interface.md."
  }

  assert {
    condition = (
      length(azurerm_kubernetes_cluster.this.key_vault_secrets_provider) == 1 &&
      azurerm_kubernetes_cluster.this.key_vault_secrets_provider[0].secret_rotation_enabled == true &&
      azurerm_kubernetes_cluster.this.key_vault_secrets_provider[0].secret_rotation_interval == "2m"
    )
    error_message = "The Key Vault secrets provider must be on by default, rotating every 2 minutes."
  }

  assert {
    condition     = length(azurerm_user_assigned_identity.cluster) == 1 && length(azurerm_role_assignment.cluster_subnet) == 0 && length(azurerm_role_assignment.cluster_pod_subnet) == 0
    error_message = "With no identity and no subnet, the module creates an identity and grants it nothing."
  }

  assert {
    condition = (
      length(azurerm_monitor_diagnostic_setting.cluster) == 0 &&
      length(azurerm_monitor_scheduled_query_rules_alert_v2.security) == 0 &&
      length(azurerm_role_assignment.cluster_admins) == 0
    )
    error_message = "Logs, alerts and admin role assignments must be off unless passed."
  }
}

run "dns_prefix_from_a_name_with_underscores" {
  command = plan

  variables {
    name = "aks_example"
  }

  assert {
    condition     = azurerm_kubernetes_cluster.this.dns_prefix == "aks-example"
    error_message = "'_' in the name must become '-' in the DNS prefix."
  }
}

run "tags_reach_the_node_pool" {
  command = plan

  variables {
    tags = { environment = "test" }
  }

  assert {
    condition     = azurerm_kubernetes_cluster.this.tags == tomap({ environment = "test" }) && azurerm_kubernetes_cluster.this.default_node_pool[0].tags == tomap({ environment = "test" })
    error_message = "Tags must be on the cluster and the node pool."
  }
}

# ---------------------------------------------------------------- identity

run "created_identity_gets_the_subnet_role" {
  command = plan

  variables {
    vnet_subnet_id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-network/providers/Microsoft.Network/virtualNetworks/vnet-example/subnets/snet-nodes"
  }

  assert {
    condition     = length(azurerm_role_assignment.cluster_subnet) == 1
    error_message = "A created identity with a subnet must get one role assignment."
  }

  assert {
    condition = (
      azurerm_role_assignment.cluster_subnet[0].scope == var.vnet_subnet_id &&
      azurerm_role_assignment.cluster_subnet[0].role_definition_name == "Network Contributor"
    )
    error_message = "The grant must be Network Contributor on the node subnet only."
  }

  assert {
    condition     = azurerm_kubernetes_cluster.this.default_node_pool[0].vnet_subnet_id == var.vnet_subnet_id
    error_message = "The node pool must use the subnet."
  }
}

run "custom_role_by_id" {
  command = plan

  variables {
    vnet_subnet_id               = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-network/providers/Microsoft.Network/virtualNetworks/vnet-example/subnets/snet-nodes"
    cluster_identity_subnet_role = "/subscriptions/00000000-0000-0000-0000-000000000000/providers/Microsoft.Authorization/roleDefinitions/00000000-0000-0000-0000-000000000001"
  }

  assert {
    # role_definition_name is computed by Azure from the ID, so only the ID is known at plan.
    condition     = azurerm_role_assignment.cluster_subnet[0].role_definition_id == var.cluster_identity_subnet_role
    error_message = "A role starting with '/' must be used as a role definition ID."
  }
}

run "passed_identity_gets_nothing" {
  command = plan

  variables {
    cluster_identity = { id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-identity/providers/Microsoft.ManagedIdentity/userAssignedIdentities/id-example" }
    vnet_subnet_id   = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-network/providers/Microsoft.Network/virtualNetworks/vnet-example/subnets/snet-nodes"
  }

  assert {
    condition     = length(azurerm_user_assigned_identity.cluster) == 0 && length(azurerm_role_assignment.cluster_subnet) == 0
    error_message = "With a passed identity the module creates no identity and grants nothing."
  }

  assert {
    condition     = azurerm_kubernetes_cluster.this.identity[0].identity_ids == toset([var.cluster_identity.id])
    error_message = "The cluster must use the passed identity."
  }

  assert {
    condition     = output.cluster_identity.id == var.cluster_identity.id
    error_message = "The cluster_identity output must show the passed identity."
  }
}

# ---------------------------------------------------------------- network

run "user_defined_routing_with_a_subnet" {
  command = plan

  variables {
    vnet_subnet_id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-network/providers/Microsoft.Network/virtualNetworks/vnet-example/subnets/snet-nodes"
    outbound_type  = "userDefinedRouting"
  }

  assert {
    condition     = azurerm_kubernetes_cluster.this.network_profile[0].outbound_type == "userDefinedRouting"
    error_message = "outbound_type must reach the network profile."
  }
}

# ---------------------------------------------------------------- switches and optional tiers

run "key_vault_secrets_provider_off" {
  command = plan

  variables {
    key_vault_secrets_provider = { enabled = false }
  }

  assert {
    condition     = length(azurerm_kubernetes_cluster.this.key_vault_secrets_provider) == 0
    error_message = "enabled = false must remove the add-on."
  }

  assert {
    condition     = output.key_vault_secrets_provider_identity == null
    error_message = "The add-on identity output must be null when the add-on is off."
  }
}

run "logs_and_alerts_when_passed" {
  command = plan

  variables {
    diagnostic_settings = {
      log_analytics_workspace_id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-logs/providers/Microsoft.OperationalInsights/workspaces/log-example"
    }
    security_alerts = {
      action_group_id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-logs/providers/Microsoft.Insights/actionGroups/ag-example"
    }
  }

  assert {
    condition = (
      length(azurerm_monitor_diagnostic_setting.cluster) == 1 &&
      azurerm_monitor_diagnostic_setting.cluster[0].log_analytics_destination_type == "Dedicated" &&
      toset([for l in azurerm_monitor_diagnostic_setting.cluster[0].enabled_log : l.category]) == toset(["kube-audit-admin", "guard"])
    )
    error_message = "Diagnostics must send kube-audit-admin and guard to resource-specific tables."
  }

  assert {
    condition     = toset(keys(azurerm_monitor_scheduled_query_rules_alert_v2.security)) == toset(["pod-exec", "rbac-change"])
    error_message = "Both security alerts must be created."
  }

  assert {
    condition = alltrue([
      for a in azurerm_monitor_scheduled_query_rules_alert_v2.security :
      a.scopes == tolist([var.diagnostic_settings.log_analytics_workspace_id]) && a.action[0].action_groups == tolist([var.security_alerts.action_group_id])
    ])
    error_message = "The alerts must query the diagnostic workspace and notify the action group."
  }

  assert {
    condition     = strcontains(azurerm_monitor_scheduled_query_rules_alert_v2.security["pod-exec"].criteria[0].query, "AKSAuditAdmin")
    error_message = "The exec alert must query AKSAuditAdmin."
  }

  # The alert can't see a normal kubectl exec (docs/interface.md). Whoever reads the
  # alert must be told, so the text can't quietly go back to promising more.
  assert {
    condition = (
      strcontains(azurerm_monitor_scheduled_query_rules_alert_v2.security["pod-exec"].display_name, "SPDY") &&
      strcontains(azurerm_monitor_scheduled_query_rules_alert_v2.security["pod-exec"].description, "Doesn't see normal kubectl")
    )
    error_message = "The exec alert's name and description must say it only sees SPDY sessions."
  }
}

run "admin_groups_get_one_role_each" {
  command = plan

  variables {
    cluster_admin_groups = {
      admins    = "00000000-0000-0000-0000-00000000000a"
      operators = "00000000-0000-0000-0000-00000000000b"
    }
  }

  assert {
    condition = (
      length(azurerm_role_assignment.cluster_admins) == 2 &&
      alltrue([for r in azurerm_role_assignment.cluster_admins : r.role_definition_name == "Azure Kubernetes Service RBAC Cluster Admin" && r.principal_type == "Group"])
    )
    error_message = "Each admin group must get Azure Kubernetes Service RBAC Cluster Admin."
  }

  # Keyed by label: the group ID never becomes part of the address.
  assert {
    condition     = toset(keys(azurerm_role_assignment.cluster_admins)) == toset(["admins", "operators"])
    error_message = "Role assignments must be keyed by the caller's labels, not by group IDs."
  }
}

# The reason the input is a map: a caller who marks the group ID sensitive must not
# be refused (for_each can't take sensitive keys, but sensitive values are fine).
run "admin_group_id_can_be_sensitive" {
  command = plan

  variables {
    cluster_admin_groups = {
      admins = sensitive("00000000-0000-0000-0000-00000000000a")
    }
  }

  assert {
    condition     = length(azurerm_role_assignment.cluster_admins) == 1
    error_message = "A sensitive group ID must still produce its role assignment."
  }
}

# The usual way to do it: the whole variable is sensitive, so its labels are too.
# Both examples do this.
run "admin_groups_map_can_be_sensitive" {
  command = plan

  variables {
    cluster_admin_groups = sensitive({
      admins = "00000000-0000-0000-0000-00000000000a"
    })
  }

  assert {
    condition     = toset(keys(azurerm_role_assignment.cluster_admins)) == toset(["admins"])
    error_message = "A sensitive map must still produce its role assignments, keyed by label."
  }

  assert {
    condition     = issensitive(azurerm_role_assignment.cluster_admins["admins"].principal_id)
    error_message = "Revealing the labels must not reveal the group IDs."
  }
}

# ---------------------------------------------------------------- outputs

run "outputs" {
  command = plan

  assert {
    condition     = issensitive(output.oidc_issuer_url)
    error_message = "The issuer output must be sensitive: it contains the tenant ID."
  }

  # Terraform can't ask "does this output exist", so the file is read instead.
  assert {
    condition     = !strcontains(file("${path.module}/outputs.tf"), "output \"kube_")
    error_message = "The module must not output a kubeconfig."
  }
}

# ---------------------------------------------------------------- v0.2: a v0.1 call is unchanged

# The same inputs as every run above (public, overlay). Leaving both v0.2 inputs out
# must give exactly v0.1's cluster.
run "v01_call_is_unchanged" {
  command = plan

  assert {
    condition = (
      azurerm_kubernetes_cluster.this.network_profile[0].network_plugin == "azure" &&
      azurerm_kubernetes_cluster.this.network_profile[0].network_plugin_mode == "overlay" &&
      azurerm_kubernetes_cluster.this.network_profile[0].pod_cidr == "10.244.0.0/16" &&
      azurerm_kubernetes_cluster.this.default_node_pool[0].pod_subnet_id == null
    )
    error_message = "Without pod_subnet_id the cluster must stay overlay, with pod_cidr, exactly as in v0.1."
  }

  assert {
    condition = (
      azurerm_kubernetes_cluster.this.private_cluster_enabled == false &&
      local.private_dns_zone_id == null &&
      azurerm_kubernetes_cluster.this.private_cluster_public_fqdn_enabled == false
    )
    error_message = "Without private_cluster the API server must stay public, as in v0.1."
  }

  assert {
    condition     = nonsensitive(azurerm_kubernetes_cluster.this.api_server_access_profile[0].authorized_ip_ranges == toset(["203.0.113.10/32"]))
    error_message = "A public cluster must keep its authorized ranges."
  }

  assert {
    condition     = output.private_fqdn == null
    error_message = "private_fqdn must be null for a public cluster."
  }
}

# ---------------------------------------------------------------- v0.2: pod subnet (ADR 004)

run "pod_subnet_with_a_created_identity" {
  command = plan

  variables {
    vnet_subnet_id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-network/providers/Microsoft.Network/virtualNetworks/vnet-example/subnets/snet-nodes"
    pod_subnet_id  = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-network/providers/Microsoft.Network/virtualNetworks/vnet-example/subnets/snet-pods"
  }

  assert {
    condition = (
      azurerm_kubernetes_cluster.this.network_profile[0].network_plugin == "azure" &&
      local.network_plugin_mode == null &&
      local.pod_cidr == null
    )
    # Checked on what the module sends: the fake provider fills in any attribute AKS
    # would compute, so the planned resource can't show a null.
    error_message = "With a pod subnet the cluster must be Azure CNI with no overlay mode and no pod_cidr."
  }

  assert {
    condition = (
      azurerm_kubernetes_cluster.this.network_profile[0].network_data_plane == "cilium" &&
      azurerm_kubernetes_cluster.this.network_profile[0].network_policy == "cilium"
    )
    error_message = "Cilium must stay the data plane and policy engine with a pod subnet."
  }

  assert {
    condition     = azurerm_kubernetes_cluster.this.default_node_pool[0].pod_subnet_id == var.pod_subnet_id
    error_message = "The node pool must use the pod subnet."
  }

  assert {
    condition = (
      length(azurerm_role_assignment.cluster_subnet) == 1 &&
      length(azurerm_role_assignment.cluster_pod_subnet) == 1 &&
      azurerm_role_assignment.cluster_pod_subnet[0].scope == var.pod_subnet_id &&
      azurerm_role_assignment.cluster_pod_subnet[0].role_definition_name == "Network Contributor"
    )
    error_message = "A created identity must get the subnet role on the node subnet and on the pod subnet, and nothing wider."
  }
}

run "pod_subnet_custom_role_by_id" {
  command = plan

  variables {
    vnet_subnet_id               = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-network/providers/Microsoft.Network/virtualNetworks/vnet-example/subnets/snet-nodes"
    pod_subnet_id                = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-network/providers/Microsoft.Network/virtualNetworks/vnet-example/subnets/snet-pods"
    cluster_identity_subnet_role = "/subscriptions/00000000-0000-0000-0000-000000000000/providers/Microsoft.Authorization/roleDefinitions/00000000-0000-0000-0000-000000000001"
  }

  assert {
    condition     = azurerm_role_assignment.cluster_pod_subnet[0].role_definition_id == var.cluster_identity_subnet_role
    error_message = "The pod subnet grant must use the same custom role as the node subnet."
  }
}

run "pod_subnet_with_a_passed_identity" {
  command = plan

  variables {
    cluster_identity = { id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-identity/providers/Microsoft.ManagedIdentity/userAssignedIdentities/id-example" }
    vnet_subnet_id   = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-network/providers/Microsoft.Network/virtualNetworks/vnet-example/subnets/snet-nodes"
    pod_subnet_id    = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-network/providers/Microsoft.Network/virtualNetworks/vnet-example/subnets/snet-pods"
  }

  assert {
    condition     = length(azurerm_role_assignment.cluster_subnet) == 0 && length(azurerm_role_assignment.cluster_pod_subnet) == 0
    error_message = "A passed identity gets nothing from the module, on either subnet."
  }
}

# ---------------------------------------------------------------- v0.2: private API server (ADR 005)

run "private_cluster_with_the_system_zone" {
  command = plan

  variables {
    api_server_authorized_ip_ranges = null
    cluster_identity                = { id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-identity/providers/Microsoft.ManagedIdentity/userAssignedIdentities/id-example" }
    vnet_subnet_id                  = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-network/providers/Microsoft.Network/virtualNetworks/vnet-example/subnets/snet-nodes"
    private_cluster                 = {}
  }

  assert {
    condition = (
      azurerm_kubernetes_cluster.this.private_cluster_enabled == true &&
      azurerm_kubernetes_cluster.this.private_dns_zone_id == "System"
    )
    error_message = "private_cluster = {} must make a private cluster with AKS's own DNS zone."
  }

  assert {
    condition     = azurerm_kubernetes_cluster.this.private_cluster_public_fqdn_enabled == false
    error_message = "A private cluster must never get a public DNS name."
  }

  assert {
    condition     = length(azurerm_kubernetes_cluster.this.api_server_access_profile) == 0
    error_message = "A private cluster must send no authorized ranges."
  }

  assert {
    condition     = azurerm_kubernetes_cluster.this.run_command_enabled == false
    error_message = "Run command must stay off for a private cluster too."
  }

  assert {
    condition     = output.private_fqdn != null
    error_message = "private_fqdn must be set for a private cluster."
  }

  assert {
    condition     = length(azurerm_user_assigned_identity.cluster) == 0 && length(azurerm_role_assignment.cluster_subnet) == 0
    error_message = "A private cluster uses the passed identity, and the module grants nothing."
  }
}

run "private_cluster_with_your_own_zone" {
  command = plan

  variables {
    api_server_authorized_ip_ranges = null
    cluster_identity                = { id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-identity/providers/Microsoft.ManagedIdentity/userAssignedIdentities/id-example" }
    vnet_subnet_id                  = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-network/providers/Microsoft.Network/virtualNetworks/vnet-example/subnets/snet-nodes"
    private_cluster = {
      private_dns_zone_id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-dns/providers/Microsoft.Network/privateDnsZones/team1.privatelink.eastus2.azmk8s.io"
    }
  }

  assert {
    condition     = azurerm_kubernetes_cluster.this.private_dns_zone_id == var.private_cluster.private_dns_zone_id
    error_message = "Your own zone must reach the cluster."
  }
}

run "private_cluster_accepts_an_empty_range_list" {
  command = plan

  variables {
    api_server_authorized_ip_ranges = []
    cluster_identity                = { id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-identity/providers/Microsoft.ManagedIdentity/userAssignedIdentities/id-example" }
    vnet_subnet_id                  = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-network/providers/Microsoft.Network/virtualNetworks/vnet-example/subnets/snet-nodes"
    private_cluster                 = { private_dns_zone_id = null }
  }

  assert {
    condition     = azurerm_kubernetes_cluster.this.private_dns_zone_id == "System"
    error_message = "A null zone must mean System, and an empty range list must be accepted with private_cluster."
  }
}

run "private_and_pod_subnet_together" {
  command = plan

  variables {
    api_server_authorized_ip_ranges = null
    cluster_identity                = { id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-identity/providers/Microsoft.ManagedIdentity/userAssignedIdentities/id-example" }
    vnet_subnet_id                  = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-network/providers/Microsoft.Network/virtualNetworks/vnet-example/subnets/snet-nodes"
    pod_subnet_id                   = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-network/providers/Microsoft.Network/virtualNetworks/vnet-example/subnets/snet-pods"
    private_cluster                 = {}
    outbound_type                   = "userDefinedRouting"
  }

  assert {
    condition = (
      azurerm_kubernetes_cluster.this.private_cluster_enabled == true &&
      local.network_plugin_mode == null &&
      azurerm_kubernetes_cluster.this.default_node_pool[0].pod_subnet_id == var.pod_subnet_id &&
      azurerm_kubernetes_cluster.this.network_profile[0].outbound_type == "userDefinedRouting"
    )
    error_message = "A private cluster with a pod subnet and UDR must plan with all three."
  }
}
