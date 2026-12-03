# An AKS cluster that is secure the moment it exists (docs/adr/001-secure-by-default.md).
#
# This module creates Azure resources only. Two protections live inside the cluster
# and ship as YAML. Apply the first right after the cluster, before any workload, and
# the second into each workload namespace you create:
#
#   kubectl apply -f manifests/deny-imds.yaml
#   kubectl apply -n <namespace> -f manifests/namespace-baseline/
#
# Never apply manifests/ with -R: the baseline names no namespace, so it would deny
# ingress in whichever one is current.
#
# (docs/adr/002-in-cluster-objects-outside-terraform.md)

locals {
  create_cluster_identity = var.cluster_identity == null

  cluster_identity_id = local.create_cluster_identity ? azurerm_user_assigned_identity.cluster[0].id : var.cluster_identity.id

  # The name allows '_' and 63 characters; a DNS prefix allows neither.
  dns_prefix = coalesce(var.dns_prefix, trim(substr(replace(var.name, "_", "-"), 0, 54), "-"))

  # What the cluster is sent for the v0.2 choices. Locals, so the tests can check what
  # is sent: AKS fills these attributes in when they're left out, so the planned
  # resource can't show a null.
  network_plugin_mode = var.pod_subnet_id == null ? "overlay" : null
  pod_cidr            = var.pod_subnet_id == null ? var.network.pod_cidr : null
  private_dns_zone_id = var.private_cluster == null ? null : var.private_cluster.private_dns_zone_id
}

# The tenant Terraform runs in: AKS's Entra integration needs it.
data "azurerm_client_config" "current" {}

resource "azurerm_kubernetes_cluster" "this" {
  # Out of scope for v0.1 (DESIGN.md §2), or the caller's choice through an input:
  #checkov:skip=CKV_AZURE_115:Public by default, private through private_cluster. A public API server takes direct connections only from the required authorized IP ranges, and run command is off by default.
  #checkov:skip=CKV_AZURE_116:The Azure Policy add-on is out of scope for v0.1.
  #checkov:skip=CKV_AZURE_4:Container Insights is out of scope for v0.1. Control plane audit logs go through diagnostic_settings.
  #checkov:skip=CKV_AZURE_117:Disk encryption with a customer-managed key needs a Key Vault the module doesn't own. Platform-managed encryption applies.
  #checkov:skip=CKV_AZURE_227:Encryption at host needs a subscription feature registration first; out of scope for v0.1.
  #checkov:skip=CKV_AZURE_170:sku_tier is an input; Free is the default for labs and tests, Standard is recommended for production.
  #checkov:skip=CKV_AZURE_171:automatic_upgrade_channel is an input, off by default so the version changes only when the caller changes it.
  #checkov:skip=CKV_AZURE_226:os_disk_type is an input; many small VM sizes, the default included, have no ephemeral OS disk.
  #checkov:skip=CKV_AZURE_232:One system pool in v0.1; user pools are added beside the module.
  # False positives when checkov scans an example and can't resolve values passed
  # through the module (the root module passes both):
  #checkov:skip=CKV_AZURE_6:Authorized ranges are required for a public API server (an empty list or /0 is refused at plan time), and a private one has no public endpoint (variables.tf, tests/refusals.tftest.hcl).
  #checkov:skip=CKV_AZURE_168:max_pods defaults to 110 (variables.tf).

  name                = var.name
  location            = var.location
  resource_group_name = var.resource_group_name
  dns_prefix          = local.dns_prefix
  node_resource_group = var.node_resource_group_name
  sku_tier            = var.sku_tier
  tags                = var.tags

  # Nothing upgrades unless this value or an upgrade channel changes it.
  kubernetes_version        = var.kubernetes_version
  automatic_upgrade_channel = var.automatic_upgrade_channel
  node_os_upgrade_channel   = var.node_os_upgrade_channel

  # ---- sign-in: Entra only, authorized by Azure RBAC (always on)

  # Kubernetes RBAC stays on: AKS's own components are authorized by it.
  role_based_access_control_enabled = true

  # No admin certificate. With local accounts on, AKS hands out a certificate in
  # system:masters, valid for about two years, that skips Entra and every RBAC check.
  # Starting with them off means one never exists.
  local_account_disabled = true

  # People sign in with Entra ID (kubectl gets a token through kubelogin), and the
  # Azure RBAC webhook checks each request against Azure role assignments.
  # admin_group_object_ids is never set: it would create a cluster-admin binding that
  # only kubectl can see. Admin access is a role assignment instead (access.tf).
  # Entra integration can't be turned off once on.
  azure_active_directory_role_based_access_control {
    azure_rbac_enabled = true
    tenant_id          = sensitive(data.azurerm_client_config.current.tenant_id)
  }

  # ---- pods reach Azure as their own identity (always on)

  # Publishes the keys Entra uses to trust tokens the cluster gives to pods. Can't be
  # turned off once on.
  oidc_issuer_enabled = true

  # The webhook that gives labelled pods a token for Entra and the AZURE_* variables
  # an Azure SDK reads to exchange it.
  workload_identity_enabled = true

  # Default on, switchable: pods mount Key Vault secrets as files, fetched as the
  # pod's own workload identity. AKS also attaches an identity for this add-on to the
  # nodes; grant it nothing (see the key_vault_secrets_provider_identity output).
  dynamic "key_vault_secrets_provider" {
    for_each = var.key_vault_secrets_provider.enabled ? [1] : []
    content {
      secret_rotation_enabled  = var.key_vault_secrets_provider.secret_rotation_enabled
      secret_rotation_interval = var.key_vault_secrets_provider.secret_rotation_interval
    }
  }

  # ---- who the cluster acts as in Azure

  # User-assigned, never system-assigned: a system-assigned identity can't be granted
  # anything before the cluster exists, and isn't supported on your own subnet with a
  # route table.
  identity {
    type         = "UserAssigned"
    identity_ids = [local.cluster_identity_id]
  }

  # ---- nodes

  default_node_pool {
    name = var.default_node_pool.name
    # Same version as the control plane: a pool can't run ahead of it.
    orchestrator_version = var.kubernetes_version
    vm_size              = var.default_node_pool.vm_size
    node_count           = var.default_node_pool.node_count
    vnet_subnet_id       = var.vnet_subnet_id
    zones                = length(var.default_node_pool.zones) > 0 ? var.default_node_pool.zones : null

    # Null keeps overlay. Set, pods get VNet addresses from this subnet (ADR 004).
    pod_subnet_id = var.pod_subnet_id

    # Set explicitly: the default can be a 128 GB Premium disk, and the size can't be
    # changed once the pool exists.
    os_disk_type    = var.default_node_pool.os_disk_type
    os_disk_size_gb = var.default_node_pool.os_disk_size_gb

    # With overlay this only caps pods per node. With a pod subnet each pod also takes
    # a VNet address, so size the pod subnet for nodes x max_pods.
    max_pods = var.default_node_pool.max_pods

    # When a change needs new nodes, AKS replaces the pool through a temporary one
    # instead of the change failing.
    temporary_name_for_rotation = "tmp"

    # Cluster tags don't reach node pools.
    tags = var.tags

    upgrade_settings {
      max_surge = var.default_node_pool.max_surge
    }
  }

  # Nodes come only from the pool above. Auto would turn on node auto-provisioning,
  # which creates VMs on demand (out of scope for v0.1).
  node_provisioning_profile {
    mode = "Manual"
  }

  # ---- network (plugin, mode, data plane and policy fixed: docs/interface.md)

  network_profile {
    # Overlay (default): pods get addresses from pod_cidr, a private range outside the
    # VNet, and traffic leaving the cluster takes the node's address. With
    # pod_subnet_id, no mode: pods use real addresses from that subnet (ADR 004).
    network_plugin      = "azure"
    network_plugin_mode = local.network_plugin_mode

    # Cilium moves the packets with eBPF and enforces network policy (the default
    # engine accepts a NetworkPolicy and ignores it). Set at creation: changing it
    # later is one-way, and azurerm plans none -> cilium as a cluster replacement.
    # Linux nodes only.
    network_data_plane = "cilium"
    network_policy     = "cilium"

    pod_cidr       = local.pod_cidr
    service_cidr   = var.network.service_cidr
    dns_service_ip = var.network.dns_service_ip

    outbound_type     = var.outbound_type
    load_balancer_sku = "standard"
  }

  # ---- API server: public with authorized ranges (default), or private (ADR 005)

  # Public: it accepts direct connections only from these ranges (never empty for a
  # public cluster: variables.tf). Private: no block, because the ranges only apply to
  # a public endpoint and the module refuses them.
  dynamic "api_server_access_profile" {
    for_each = var.private_cluster == null ? [1] : []
    content {
      authorized_ip_ranges = var.api_server_authorized_ip_ranges
    }
  }

  # Private: the API server gets a private endpoint in the node subnet, and a private
  # DNS zone (AKS's own, or yours) resolves its name on linked networks.
  private_cluster_enabled = var.private_cluster != null
  private_dns_zone_id     = local.private_dns_zone_id

  # Never a public DNS name for a private API server: it would only advertise the
  # cluster. Always set (azurerm's default is the same, false), so the plan says so.
  private_cluster_public_fqdn_enabled = false

  # az aks command invoke goes through the Azure API, so neither the ranges above nor
  # a private endpoint limit it. Always set, because azurerm's default is true.
  run_command_enabled = var.run_command_enabled

  # A module-created identity must hold its subnet roles before AKS checks the subnets.
  depends_on = [azurerm_role_assignment.cluster_subnet, azurerm_role_assignment.cluster_pod_subnet]
}
