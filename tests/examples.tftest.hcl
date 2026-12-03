# Plans every configuration that calls the module the way a caller would. terraform
# validate isn't enough: input values are unknown then, so it can't see a sensitive
# for_each key or a count that isn't known at plan time.

mock_provider "azurerm" {
  mock_data "azurerm_client_config" {
    defaults = {
      tenant_id       = "00000000-0000-0000-0000-000000000000"
      subscription_id = "00000000-0000-0000-0000-000000000000"
    }
  }
}

variables {
  kubernetes_version   = "1.36"
  cluster_admin_groups = { admins = "00000000-0000-0000-0000-00000000000a" }
}

run "example_minimal" {
  command = plan

  module {
    source = "./examples/minimal"
  }

  variables {
    authorized_ip_ranges = ["203.0.113.10/32"]
    tags                 = { environment = "test" }
  }

  assert {
    condition     = azurerm_resource_group.this.tags["environment"] == "test"
    error_message = "The minimal example must pass its tags to the resource group."
  }
}

run "example_hub_spoke_udr" {
  command = plan

  module {
    source = "./examples/hub-spoke-udr"
  }

  variables {
    admin_ip_ranges            = ["203.0.113.10/32"]
    firewall_private_ip        = "10.0.1.4"
    firewall_public_ip         = "198.51.100.20"
    log_analytics_workspace_id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-hub/providers/Microsoft.OperationalInsights/workspaces/log-hub"
    action_group_id            = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-hub/providers/Microsoft.Insights/actionGroups/ag-hub-alerts"
  }

  assert {
    condition     = azurerm_route_table.nodes.name == "rt-aks-nodes"
    error_message = "The hub-spoke example must plan."
  }
}

run "integration_full_filter_off" {
  command = plan

  module {
    source = "./tests/integration/full"
  }

  variables {
    authorized_ip_ranges = ["203.0.113.10/32"]
    alert_email          = "tester@example.com"
    audit_filter_enabled = false
  }

  assert {
    condition     = length(module.audit_filter) == 0
    error_message = "The first apply must not create the filter."
  }
}

run "integration_full_filter_on" {
  command = plan

  module {
    source = "./tests/integration/full"
  }

  variables {
    authorized_ip_ranges = ["203.0.113.10/32"]
    alert_email          = "tester@example.com"
    audit_filter_enabled = true
  }

  assert {
    condition     = length(module.audit_filter) == 1
    error_message = "The second apply must create the filter."
  }
}

run "integration_private_flat" {
  command = plan

  module {
    source = "./tests/integration/private-flat"
  }

  assert {
    condition     = length(azurerm_bastion_host.this) == 0
    error_message = "The way in must be off by default: Bastion costs while it exists."
  }

  assert {
    condition = (
      length(azurerm_subnet.pods.delegation) == 1 &&
      azurerm_subnet.pods.delegation[0].name == "aks-delegation" &&
      azurerm_subnet.pods.delegation[0].service_delegation[0].name == "Microsoft.ContainerService/managedClusters" &&
      toset(azurerm_subnet.pods.delegation[0].service_delegation[0].actions) == toset(["Microsoft.Network/virtualNetworks/subnets/join/action"]) &&
      length(azurerm_subnet.nodes.delegation) == 0
    )
    error_message = "The pod subnet must declare the delegation AKS adds, or later plans try to remove it. The node subnet must stay undelegated."
  }
}

run "integration_private_flat_with_bastion" {
  command = plan

  module {
    source = "./tests/integration/private-flat"
  }

  variables {
    bastion_enabled = true
  }

  assert {
    condition = (
      length(azurerm_bastion_host.this) == 1 &&
      azurerm_bastion_host.this[0].sku == "Standard" &&
      azurerm_bastion_host.this[0].tunneling_enabled == true
    )
    error_message = "bastion_enabled must create a Standard Bastion with native client tunneling."
  }
}
