# A cluster in a spoke of a hub-spoke landing zone:
#
#   hub (the platform's): firewall, Log Analytics workspace, action group
#     ▲ peering (not shown: the platform owns it)
#   spoke (this example): VNet, node subnet + NSG, route table 0.0.0.0/0 -> firewall
#     └── AKS: egress through the firewall (userDefinedRouting), no public IP of its own
#
# What it shows beyond the minimal example:
#   - your own cluster identity, granted its network rights before the cluster exists;
#   - userDefinedRouting, which needs your own subnet;
#   - control plane logs and the two security alerts, into the platform's workspace;
#   - a workload identity for one service account.
#
# The firewall must allow AKS's required outbound names, or nodes never register
# (Microsoft Learn: "Outbound network and FQDN rules for AKS clusters").
# Put modules/workspace-audit-filter on the platform's workspace before this applies:
# kube-audit-admin measured 33-38 MB an hour unfiltered on idle one-node clusters.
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
  features {}
}

# ---------------------------------------------------------------- spoke network

resource "azurerm_resource_group" "this" {
  name     = "rg-aks-spoke-example"
  location = var.location
}

resource "azurerm_virtual_network" "spoke" {
  name                = "vnet-aks-spoke-example"
  resource_group_name = azurerm_resource_group.this.name
  location            = azurerm_resource_group.this.location
  address_space       = ["10.20.0.0/22"]
}

# With overlay this holds node addresses only (one per node, plus spares for
# upgrades), so a /24 is plenty.
resource "azurerm_subnet" "nodes" {
  name                 = "snet-aks-nodes"
  resource_group_name  = azurerm_resource_group.this.name
  virtual_network_name = azurerm_virtual_network.spoke.name
  address_prefixes     = ["10.20.0.0/24"]
}

# Azure's default rules only: VNet and load balancer traffic in, nothing in from the
# internet. AKS adds its own rules on the node NICs as Services need them.
resource "azurerm_network_security_group" "nodes" {
  name                = "nsg-aks-nodes"
  resource_group_name = azurerm_resource_group.this.name
  location            = azurerm_resource_group.this.location
}

resource "azurerm_subnet_network_security_group_association" "nodes" {
  subnet_id                 = azurerm_subnet.nodes.id
  network_security_group_id = azurerm_network_security_group.nodes.id
}

# Everything leaving the spoke goes to the hub firewall. AKS checks this route
# exists before it creates a userDefinedRouting cluster.
resource "azurerm_route_table" "nodes" {
  name                          = "rt-aks-nodes"
  resource_group_name           = azurerm_resource_group.this.name
  location                      = azurerm_resource_group.this.location
  bgp_route_propagation_enabled = false

  route {
    name                   = "default-to-firewall"
    address_prefix         = "0.0.0.0/0"
    next_hop_type          = "VirtualAppliance"
    next_hop_in_ip_address = var.firewall_private_ip
  }
}

resource "azurerm_subnet_route_table_association" "nodes" {
  subnet_id      = azurerm_subnet.nodes.id
  route_table_id = azurerm_route_table.nodes.id
}

# ---------------------------------------------------------------- cluster identity

# Your own identity, so its rights exist before the cluster does, and whoever runs
# the module needs no rights on the network.
resource "azurerm_user_assigned_identity" "cluster" {
  name                = "id-aks-spoke-example"
  resource_group_name = azurerm_resource_group.this.name
  location            = azurerm_resource_group.this.location
}

# Read and join the node subnet. Network Contributor is what Microsoft documents; a
# custom role with subnets/read and subnets/join/action is narrower.
resource "azurerm_role_assignment" "cluster_subnet" {
  scope                = azurerm_subnet.nodes.id
  role_definition_name = "Network Contributor"
  principal_id         = azurerm_user_assigned_identity.cluster.principal_id
  principal_type       = "ServicePrincipal"
}

# Read the route table AKS checks for the default route. Microsoft lists
# routeTables/routes read and write when the route table sits outside the cluster's
# resource group; granted here so the example works either way.
resource "azurerm_role_assignment" "cluster_route_table" {
  scope                = azurerm_route_table.nodes.id
  role_definition_name = "Network Contributor"
  principal_id         = azurerm_user_assigned_identity.cluster.principal_id
  principal_type       = "ServicePrincipal"
}

# ---------------------------------------------------------------- cluster

module "aks" {
  source = "../.."

  name                = "aks-spoke-example"
  resource_group_name = azurerm_resource_group.this.name
  location            = azurerm_resource_group.this.location
  kubernetes_version  = var.kubernetes_version
  sku_tier            = "Standard" # uptime SLA: the production choice

  # Nodes reach the API server through the firewall, so its public IP is here too.
  api_server_authorized_ip_ranges = concat(var.admin_ip_ranges, ["${var.firewall_public_ip}/32"])

  vnet_subnet_id   = azurerm_subnet.nodes.id
  outbound_type    = "userDefinedRouting"
  cluster_identity = { id = azurerm_user_assigned_identity.cluster.id }

  # Must not overlap the hub, the spokes or on-premises.
  network = {
    pod_cidr       = "10.244.0.0/16"
    service_cidr   = "10.245.0.0/16"
    dns_service_ip = "10.245.0.10"
  }

  # Production shape: three nodes, one per zone.
  default_node_pool = {
    node_count = 3
    zones      = ["1", "2", "3"]
  }

  diagnostic_settings = {
    log_analytics_workspace_id = var.log_analytics_workspace_id
  }

  security_alerts = {
    action_group_id = var.action_group_id
  }

  cluster_admin_groups = var.cluster_admin_groups

  tags = var.tags

  # AKS checks the subnet, its route and the identity's rights when it creates the
  # cluster, so all three exist first.
  depends_on = [
    azurerm_role_assignment.cluster_subnet,
    azurerm_role_assignment.cluster_route_table,
    azurerm_subnet_route_table_association.nodes,
    azurerm_subnet_network_security_group_association.nodes,
  ]
}

# ---------------------------------------------------------------- a workload identity

# Pods running as service account "app/reader" act as this identity. Grant it what
# the app needs (for example Key Vault Secrets User on one vault) beside this.
module "app_identity" {
  source = "../../modules/workload-identity"

  name                = "id-app-reader-example"
  resource_group_name = azurerm_resource_group.this.name
  location            = azurerm_resource_group.this.location
  oidc_issuer_url     = module.aks.oidc_issuer_url
  service_accounts    = [{ namespace = "app", name = "reader" }]
}
