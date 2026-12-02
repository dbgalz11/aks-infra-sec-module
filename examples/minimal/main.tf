# The smallest call: a cluster in a new resource group, with a VNet AKS manages and a
# public IP for egress. Still secure by default: Entra-only sign-in, no admin
# certificate, Cilium network policy, workload identity, run command off, and an API
# server that accepts direct connections only from your ranges.
#
#   terraform init
#   terraform apply
#   az aks get-credentials -g <resource group> -n <cluster>
#   kubectl apply -f ../../manifests/deny-imds.yaml      # before any workload
#   kubectl apply -n <namespace> -f ../../manifests/namespace-baseline/   # each namespace
#
# The subscription comes from ARM_SUBSCRIPTION_ID (or az account set). Its resource
# providers must already be registered: azurerm 5 registers none by default
# (tests/integration/README.md, "Before you start").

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

variable "location" {
  description = "Azure region."
  type        = string
  default     = "eastus2"
}

variable "kubernetes_version" {
  description = "A supported minor, for example 1.36 (az aks get-versions -l <region>)."
  type        = string
}

variable "authorized_ip_ranges" {
  description = "Your public IP as a /32, and any other range that should reach the API server."
  type        = list(string)
  sensitive   = true
}

variable "cluster_admin_groups" {
  description = "Entra groups that may administer the cluster, as label => object ID. With none, nobody can sign in until a role is granted."
  type        = map(string)
  default     = {}
  sensitive   = true
}

variable "tags" {
  description = "Tags for the resource group and everything the module creates. AKS copies the cluster's tags to the node resource group, so set these if a policy requires tags on resource groups."
  type        = map(string)
  default     = {}
}

resource "azurerm_resource_group" "this" {
  name     = "rg-aks-minimal-example"
  location = var.location
  tags     = var.tags
}

module "aks" {
  source = "../.."

  name                            = "aks-minimal-example"
  resource_group_name             = azurerm_resource_group.this.name
  location                        = azurerm_resource_group.this.location
  kubernetes_version              = var.kubernetes_version
  api_server_authorized_ip_ranges = var.authorized_ip_ranges
  cluster_admin_groups            = var.cluster_admin_groups
  tags                            = var.tags
}

output "get_credentials" {
  description = "Sign in with Entra; there is no admin kubeconfig."
  value       = "az aks get-credentials -g ${azurerm_resource_group.this.name} -n ${module.aks.name}"
}
