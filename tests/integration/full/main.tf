# Integration test 2: what examples/minimal doesn't cover. Steps and checks are in
# ../README.md. A throwaway setup, not an example to copy.
#
#   - an identity the module creates, on a subnet passed to it (the role grant must
#     work in time for the cluster's create);
#   - the two alerts on a brand-new workspace, emailing a real address;
#   - modules/workspace-audit-filter, applied for real, with log volume measured
#     before and after;
#   - manifests/namespace-baseline.
#
# Two applies, on purpose: audit_filter_enabled = false first (measure the raw
# volume), then true. The second also proves the filter can be attached to a live
# workspace.
#
# The subscription comes from ARM_SUBSCRIPTION_ID (or az account set).

terraform {
  required_version = ">= 1.9"

  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = ">= 5.13, < 6.0"
    }
  }
}

provider "azurerm" {
  features {
    # A deleted workspace is otherwise recoverable for 14 days, and the next run
    # would get the old one back, with its old logs.
    log_analytics_workspace {
      permanently_delete_on_destroy = true
    }
  }
}

data "azurerm_client_config" "current" {}

locals {
  resource_group_name = "rg-aks-integration-full"
  vnet_name           = "vnet-aks-integration-full"
  subnet_name         = "snet-aks-nodes"
  workspace_name      = "log-aks-integration-full"

  resource_group_id = "/subscriptions/${data.azurerm_client_config.current.subscription_id}/resourceGroups/${local.resource_group_name}"

  # Both IDs are built from names, not read from the resources:
  #
  # - Subnet: when the module creates the identity, whether to grant its subnet role
  #   depends on this ID, so it must be known at plan time (docs/interface.md). The
  #   ID of a subnet created in the same apply isn't. depends_on below puts back the
  #   ordering that reading it would have given.
  # - Workspace: the filter's rule needs the workspace's ID and the workspace needs
  #   the rule's, so reading both resources would be a cycle.
  subnet_id    = "${local.resource_group_id}/providers/Microsoft.Network/virtualNetworks/${local.vnet_name}/subnets/${local.subnet_name}"
  workspace_id = "${local.resource_group_id}/providers/Microsoft.OperationalInsights/workspaces/${local.workspace_name}"
}

resource "azurerm_resource_group" "this" {
  name     = local.resource_group_name
  location = var.location
  tags     = var.tags
}

# ---------------------------------------------------------------- network

resource "azurerm_virtual_network" "this" {
  name                = local.vnet_name
  resource_group_name = azurerm_resource_group.this.name
  location            = azurerm_resource_group.this.location
  address_space       = ["10.30.0.0/22"]
  tags                = var.tags
}

resource "azurerm_subnet" "nodes" {
  name                 = local.subnet_name
  resource_group_name  = azurerm_resource_group.this.name
  virtual_network_name = azurerm_virtual_network.this.name
  address_prefixes     = ["10.30.0.0/24"]
}

# Azure's default rules only: nothing in from the internet.
resource "azurerm_network_security_group" "nodes" {
  name                = "nsg-aks-nodes"
  resource_group_name = azurerm_resource_group.this.name
  location            = azurerm_resource_group.this.location
  tags                = var.tags
}

resource "azurerm_subnet_network_security_group_association" "nodes" {
  subnet_id                 = azurerm_subnet.nodes.id
  network_security_group_id = azurerm_network_security_group.nodes.id
}

# ---------------------------------------------------------------- logs and email

# The cap is the safety net if the filter doesn't work: at 1 GB a day, the raw
# volume (about 38 MB an hour) fits, and a mistake can't run up a bill. Azure can
# overshoot a cap a little.
resource "azurerm_log_analytics_workspace" "this" {
  name                = local.workspace_name
  resource_group_name = azurerm_resource_group.this.name
  location            = azurerm_resource_group.this.location
  sku                 = "PerGB2018"
  retention_in_days   = 30
  daily_quota_gb      = 1
  tags                = var.tags

  # What turns the filter on. Null on the first apply.
  data_collection_rule_id = one(module.audit_filter[*].data_collection_rule_id)
}

# Second apply only: by then, the workspace its rule points at exists.
module "audit_filter" {
  source = "../../../modules/workspace-audit-filter"
  count  = var.audit_filter_enabled ? 1 : 0

  name                       = "dcr-aks-integration-full"
  resource_group_name        = azurerm_resource_group.this.name
  location                   = azurerm_resource_group.this.location
  log_analytics_workspace_id = local.workspace_id
  tags                       = var.tags
}

resource "azurerm_monitor_action_group" "this" {
  name                = "ag-aks-integration-full"
  resource_group_name = azurerm_resource_group.this.name
  short_name          = "aksinttest"
  tags                = var.tags

  email_receiver {
    name                    = "tester"
    email_address           = var.alert_email
    use_common_alert_schema = true
  }
}

# ---------------------------------------------------------------- cluster

# cluster_identity is left out on purpose: the module creates the identity and
# grants it Network Contributor on the subnet just before it creates the cluster.
# A new role can take minutes to work in Azure. If the create fails with a
# permission error on the subnet, that's a finding: record it.
module "aks" {
  source = "../../.."

  name                            = "aks-integration-full"
  resource_group_name             = azurerm_resource_group.this.name
  location                        = azurerm_resource_group.this.location
  kubernetes_version              = var.kubernetes_version
  api_server_authorized_ip_ranges = var.authorized_ip_ranges
  cluster_admin_groups            = var.cluster_admin_groups

  vnet_subnet_id = local.subnet_id

  diagnostic_settings = {
    log_analytics_workspace_id = azurerm_log_analytics_workspace.this.id
  }

  security_alerts = {
    action_group_id = azurerm_monitor_action_group.this.id
  }

  tags = var.tags

  # The network only. Not the workspace: its second-apply change would make
  # Terraform put off the module's data sources until apply.
  depends_on = [azurerm_subnet_network_security_group_association.nodes]
}
