# Integration test 3 (v0.2): a private API server and a pod subnet, on one cluster.
# Steps and checks are in ../README.md. A throwaway setup, not an example to copy.
#
#   - pod_subnet_id: pods get addresses from snet-aks-pods (docs/adr/004);
#   - private_cluster: no public endpoint and no public DNS name (docs/adr/005);
#   - a passed identity with the documented rights, granted here before the cluster;
#   - optionally, Azure Bastion as the test's way in. kubectl from your machine can't
#     reach a private API server otherwise, and run command stays off.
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

locals {
  resource_group_name = "rg-aks-integration-private-flat"
  vnet_name           = "vnet-aks-integration-private-flat"
}

resource "azurerm_resource_group" "this" {
  name     = local.resource_group_name
  location = var.location
  tags     = var.tags
}

# ---------------------------------------------------------------- network

# 10.40.0.0/22: nodes in .0/24, pods in .1/24 (a few nodes x 110 pods fits with room),
# Bastion in .2/26. Pick other ranges if these overlap a network you'll connect.
resource "azurerm_virtual_network" "this" {
  name                = local.vnet_name
  resource_group_name = azurerm_resource_group.this.name
  location            = azurerm_resource_group.this.location
  address_space       = ["10.40.0.0/22"]
  tags                = var.tags
}

resource "azurerm_subnet" "nodes" {
  name                 = "snet-aks-nodes"
  resource_group_name  = azurerm_resource_group.this.name
  virtual_network_name = azurerm_virtual_network.this.name
  address_prefixes     = ["10.40.0.0/24"]
}

resource "azurerm_subnet" "pods" {
  #checkov:skip=CKV2_AZURE_31:Throwaway test setup. Test 3 ran with no NSG on the pod subnet; the node subnet has one.
  name                 = "snet-aks-pods"
  resource_group_name  = azurerm_resource_group.this.name
  virtual_network_name = azurerm_virtual_network.this.name
  address_prefixes     = ["10.40.1.0/24"]

  # AKS delegates the pod subnet to itself once the cluster exists. Declared here so
  # later plans don't try to remove it (seen in test 3). The node subnet stays undelegated.
  delegation {
    name = "aks-delegation"
    service_delegation {
      name    = "Microsoft.ContainerService/managedClusters"
      actions = ["Microsoft.Network/virtualNetworks/subnets/join/action"]
    }
  }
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

# ---------------------------------------------------------------- the cluster's identity

# Passed to the module: a private cluster needs one (docs/adr/005). Its rights are
# granted here, before the cluster exists.
resource "azurerm_user_assigned_identity" "cluster" {
  name                = "id-aks-integration-private-flat"
  resource_group_name = azurerm_resource_group.this.name
  location            = azurerm_resource_group.this.location
  tags                = var.tags
}

# The documented rights (Microsoft Learn): Network Contributor on the node and pod
# subnets, and on the VNet for the private DNS zone link. Whether something narrower
# is enough isn't tested yet: change identity_vnet_role to try it.
resource "azurerm_role_assignment" "nodes" {
  scope                = azurerm_subnet.nodes.id
  role_definition_name = "Network Contributor"
  principal_id         = azurerm_user_assigned_identity.cluster.principal_id
  principal_type       = "ServicePrincipal"
}

resource "azurerm_role_assignment" "pods" {
  scope                = azurerm_subnet.pods.id
  role_definition_name = "Network Contributor"
  principal_id         = azurerm_user_assigned_identity.cluster.principal_id
  principal_type       = "ServicePrincipal"
}

resource "azurerm_role_assignment" "vnet" {
  scope                = azurerm_virtual_network.this.id
  role_definition_name = var.identity_vnet_role
  principal_id         = azurerm_user_assigned_identity.cluster.principal_id
  principal_type       = "ServicePrincipal"
}

# ---------------------------------------------------------------- cluster

module "aks" {
  source = "../../.."

  name                 = "aks-integration-private-flat"
  resource_group_name  = azurerm_resource_group.this.name
  location             = azurerm_resource_group.this.location
  kubernetes_version   = var.kubernetes_version
  cluster_admin_groups = var.cluster_admin_groups

  cluster_identity = { id = azurerm_user_assigned_identity.cluster.id }
  vnet_subnet_id   = azurerm_subnet.nodes.id
  pod_subnet_id    = azurerm_subnet.pods.id

  # No authorized ranges: a private API server can't use them.
  private_cluster = {}

  tags = var.tags

  # The grants must exist before AKS checks them, and the NSG before the nodes.
  depends_on = [
    azurerm_role_assignment.nodes,
    azurerm_role_assignment.pods,
    azurerm_role_assignment.vnet,
    azurerm_subnet_network_security_group_association.nodes,
  ]
}

# ---------------------------------------------------------------- the way in (optional)

# Off by default. Standard, with native client tunneling and IP-based connections, so
# az aks bastion (or az network bastion tunnel to the API server's private address)
# can carry kubectl from your machine. It costs while it exists: destroy it with the
# rest. Not part of the module: a real caller's network path is their own.
resource "azurerm_subnet" "bastion" {
  count = var.bastion_enabled ? 1 : 0
  #checkov:skip=CKV2_AZURE_31:An NSG on AzureBastionSubnet needs the rules Azure Bastion requires; this throwaway setup uses Bastion's own defaults.

  # Azure requires exactly this name, and at least /26.
  name                 = "AzureBastionSubnet"
  resource_group_name  = azurerm_resource_group.this.name
  virtual_network_name = azurerm_virtual_network.this.name
  address_prefixes     = ["10.40.2.0/26"]
}

resource "azurerm_public_ip" "bastion" {
  count = var.bastion_enabled ? 1 : 0

  name                = "pip-bastion-aks-integration-private-flat"
  resource_group_name = azurerm_resource_group.this.name
  location            = azurerm_resource_group.this.location
  allocation_method   = "Static"
  sku                 = "Standard"
  tags                = var.tags
}

resource "azurerm_bastion_host" "this" {
  count = var.bastion_enabled ? 1 : 0

  name                = "bas-aks-integration-private-flat"
  resource_group_name = azurerm_resource_group.this.name
  location            = azurerm_resource_group.this.location
  sku                 = "Standard"
  tunneling_enabled   = true
  ip_connect_enabled  = true
  tags                = var.tags

  ip_configuration {
    name                 = "ipconfig"
    subnet_id            = azurerm_subnet.bastion[0].id
    public_ip_address_id = azurerm_public_ip.bastion[0].id
  }
}
