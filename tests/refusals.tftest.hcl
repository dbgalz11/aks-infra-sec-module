# Every input the module refuses, refused at plan time. Each run passes only if
# exactly the named input fails validation.

# The same fake provider as cluster.tftest.hcl: the plan still runs azurerm's input
# checks on everything that isn't refused, so the fake IDs must look real.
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
  name                            = "aks-example"
  resource_group_name             = "rg-example"
  location                        = "eastus2"
  kubernetes_version              = "1.36"
  api_server_authorized_ip_ranges = ["203.0.113.10/32"]
}

# ---------------------------------------------------------------- the API server stays closed

run "refuses_no_authorized_ranges" {
  command = plan
  variables {
    api_server_authorized_ip_ranges = []
  }
  expect_failures = [var.api_server_authorized_ip_ranges]
}

run "refuses_an_open_range" {
  command = plan
  variables {
    api_server_authorized_ip_ranges = ["203.0.113.10/32", "0.0.0.0/0"]
  }
  expect_failures = [var.api_server_authorized_ip_ranges]
}

run "refuses_a_range_without_a_prefix" {
  command = plan
  variables {
    api_server_authorized_ip_ranges = ["203.0.113.10"]
  }
  expect_failures = [var.api_server_authorized_ip_ranges]
}

# ---------------------------------------------------------------- logs and alerts

run "refuses_kube_audit" {
  command = plan
  variables {
    diagnostic_settings = {
      log_analytics_workspace_id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-logs/providers/Microsoft.OperationalInsights/workspaces/log-example"
      categories                 = ["kube-audit", "guard"]
    }
  }
  expect_failures = [var.diagnostic_settings]
}

run "refuses_alerts_without_diagnostics" {
  command = plan
  variables {
    security_alerts = {
      action_group_id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-logs/providers/Microsoft.Insights/actionGroups/ag-example"
    }
  }
  expect_failures = [var.security_alerts]
}

run "refuses_alerts_without_kube_audit_admin" {
  command = plan
  variables {
    diagnostic_settings = {
      log_analytics_workspace_id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-logs/providers/Microsoft.OperationalInsights/workspaces/log-example"
      categories                 = ["guard"]
    }
    security_alerts = {
      action_group_id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-logs/providers/Microsoft.Insights/actionGroups/ag-example"
    }
  }
  expect_failures = [var.security_alerts]
}

run "refuses_a_bad_workspace_id" {
  command = plan
  variables {
    diagnostic_settings = {
      log_analytics_workspace_id = "log-example"
    }
  }
  expect_failures = [var.diagnostic_settings]
}

# ---------------------------------------------------------------- network

run "refuses_udr_without_a_subnet" {
  command = plan
  variables {
    outbound_type = "userDefinedRouting"
  }
  expect_failures = [var.outbound_type]
}

run "refuses_a_dns_ip_outside_the_service_range" {
  command = plan
  variables {
    network = {
      service_cidr   = "10.0.0.0/16"
      dns_service_ip = "10.1.0.10"
    }
  }
  expect_failures = [var.network]
}

# ---------------------------------------------------------------- names and shapes

run "refuses_a_bad_name" {
  command = plan
  variables {
    name = "-aks"
  }
  expect_failures = [var.name]
}

run "refuses_a_bad_kubernetes_version" {
  command = plan
  variables {
    kubernetes_version = "latest"
  }
  expect_failures = [var.kubernetes_version]
}

run "refuses_the_rotation_pool_name" {
  command = plan
  variables {
    default_node_pool = { name = "tmp" }
  }
  expect_failures = [var.default_node_pool]
}

run "refuses_a_group_id_that_isnt_a_guid" {
  command = plan
  variables {
    cluster_admin_groups = { admins = "platform-admins" }
  }
  expect_failures = [var.cluster_admin_groups]
}

run "refuses_a_group_label_with_spaces" {
  command = plan
  variables {
    cluster_admin_groups = { "platform admins" = "00000000-0000-0000-0000-00000000000a" }
  }
  expect_failures = [var.cluster_admin_groups]
}

run "refuses_a_bad_identity_id" {
  command = plan
  variables {
    cluster_identity = { id = "id-example" }
  }
  expect_failures = [var.cluster_identity]
}

run "refuses_a_null_identity_id" {
  command = plan
  variables {
    cluster_identity = { id = null }
  }
  expect_failures = [var.cluster_identity]
}

# ---------------------------------------------------------------- v0.2: private API server

run "refuses_a_public_cluster_with_no_range_list" {
  command = plan
  variables {
    api_server_authorized_ip_ranges = null
  }
  expect_failures = [var.api_server_authorized_ip_ranges]
}

run "refuses_ranges_on_a_private_cluster" {
  command = plan
  variables {
    cluster_identity = { id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-identity/providers/Microsoft.ManagedIdentity/userAssignedIdentities/id-example" }
    vnet_subnet_id   = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-network/providers/Microsoft.Network/virtualNetworks/vnet-example/subnets/snet-nodes"
    private_cluster  = {}
  }
  expect_failures = [var.api_server_authorized_ip_ranges]
}

run "refuses_a_private_cluster_without_a_subnet" {
  command = plan
  variables {
    api_server_authorized_ip_ranges = null
    cluster_identity                = { id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-identity/providers/Microsoft.ManagedIdentity/userAssignedIdentities/id-example" }
    private_cluster                 = {}
  }
  expect_failures = [var.private_cluster]
}

run "refuses_a_private_cluster_without_an_identity" {
  command = plan
  variables {
    api_server_authorized_ip_ranges = null
    vnet_subnet_id                  = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-network/providers/Microsoft.Network/virtualNetworks/vnet-example/subnets/snet-nodes"
    private_cluster                 = {}
  }
  expect_failures = [var.private_cluster]
}

run "refuses_the_none_zone" {
  command = plan
  variables {
    api_server_authorized_ip_ranges = null
    cluster_identity                = { id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-identity/providers/Microsoft.ManagedIdentity/userAssignedIdentities/id-example" }
    vnet_subnet_id                  = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-network/providers/Microsoft.Network/virtualNetworks/vnet-example/subnets/snet-nodes"
    private_cluster                 = { private_dns_zone_id = "None" }
  }
  expect_failures = [var.private_cluster]
}

run "refuses_a_zone_that_isnt_an_aks_private_zone" {
  command = plan
  variables {
    api_server_authorized_ip_ranges = null
    cluster_identity                = { id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-identity/providers/Microsoft.ManagedIdentity/userAssignedIdentities/id-example" }
    vnet_subnet_id                  = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-network/providers/Microsoft.Network/virtualNetworks/vnet-example/subnets/snet-nodes"
    private_cluster                 = { private_dns_zone_id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-dns/providers/Microsoft.Network/privateDnsZones/privatelink.blob.core.windows.net" }
  }
  expect_failures = [var.private_cluster]
}

# ---------------------------------------------------------------- v0.2: pod subnet

run "refuses_a_pod_subnet_without_a_node_subnet" {
  command = plan
  variables {
    pod_subnet_id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-network/providers/Microsoft.Network/virtualNetworks/vnet-example/subnets/snet-pods"
  }
  expect_failures = [var.pod_subnet_id]
}

run "refuses_the_node_subnet_as_the_pod_subnet" {
  command = plan
  variables {
    vnet_subnet_id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-network/providers/Microsoft.Network/virtualNetworks/vnet-example/subnets/snet-nodes"
    pod_subnet_id  = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-network/providers/Microsoft.Network/virtualNetworks/vnet-example/subnets/SNET-NODES"
  }
  expect_failures = [var.pod_subnet_id]
}

run "refuses_a_pod_subnet_in_another_vnet" {
  command = plan
  variables {
    vnet_subnet_id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-network/providers/Microsoft.Network/virtualNetworks/vnet-example/subnets/snet-nodes"
    pod_subnet_id  = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-network/providers/Microsoft.Network/virtualNetworks/vnet-other/subnets/snet-pods"
  }
  expect_failures = [var.pod_subnet_id]
}

run "refuses_a_pod_subnet_id_that_isnt_a_subnet" {
  command = plan
  variables {
    vnet_subnet_id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-network/providers/Microsoft.Network/virtualNetworks/vnet-example/subnets/snet-nodes"
    pod_subnet_id  = "snet-pods"
  }
  expect_failures = [var.pod_subnet_id]
}
