# aks-infra-sec-module

A Terraform module for an Azure Kubernetes Service (AKS) cluster that is secure the moment it exists.

Every setting here was learned on a real cluster: measured, broken, and fixed. The module is opinionated on purpose. It makes one secure shape easy to create and explains each default. To turn a protection off, you have to write an input that anyone reading your code can see.

## What you get

With only the required inputs:

- **Entra ID sign-in and Azure RBAC, with local accounts off.** No static admin certificate is ever issued, and there's no admin kubeconfig to leak. People are authorized by Azure role assignments you can see on the IAM page.
- **An API server that isn't open to everyone.** A public cluster needs at least one authorized IP range. An empty list or a `/0` is refused at plan time. A private cluster has no public endpoint or name at all.
- **Run command off.** It reaches the cluster through the Azure API, so authorized ranges don't limit it.
- **Azure CNI powered by Cilium,** so network policy is enforced, not silently ignored.
- **The OIDC issuer and workload identity,** so pods get Entra tokens for their own identity, with no stored secret.
- **The Key Vault secrets provider (CSI driver),** on by default.
- **A user-assigned cluster identity:** yours, or one the module creates with a role on your subnet.

Off unless you pass them:
- control plane audit logs to your workspace
- two security alerts (RBAC changes, and exec, attach or port-forward over SPDY)
- admin group role assignments
- a private API server (v0.2)
- a pod subnet (v0.2)

Two submodules:

- [`modules/workload-identity`](modules/workload-identity): a user-assigned identity with federated credentials for named Kubernetes service accounts.
- [`modules/workspace-audit-filter`](modules/workspace-audit-filter): an ingestion filter for the `AKSAuditAdmin` table. On idle one-node clusters it cut audit data from about 33 MB to about 0.6 MB an hour.

The reasons behind each default are in [docs/interface.md](docs/interface.md) (every input, output and refusal) and [docs/adr/](docs/adr) (the decisions). The design brief is [DESIGN.md](DESIGN.md).

## When to use Microsoft's module instead

Azure Verified Modules has an AKS module (`Azure/avm-res-containerservice-managedcluster/azurerm`). It covers far more of AKS and is supported by Microsoft. Use it when you need:

- breadth: user node pools, Windows nodes, node auto-provisioning, add-ons this module leaves out
- Microsoft support
- a setting this module doesn't expose

Use this one when you want a small, readable, secure-by-default cluster you can explain line by line.

## Usage

The module is distributed through GitHub, not the Terraform Registry. Pin a release tag:

```hcl
module "aks" {
  source = "github.com/dbgalz11/aks-infra-sec-module?ref=v0.2.0"

  name                            = "aks-example"
  resource_group_name             = "rg-aks-example"
  location                        = "eastus2"
  kubernetes_version              = "1.36"
  api_server_authorized_ip_ranges = ["203.0.113.10/32"] # your public IP
  cluster_admin_groups            = { admins = "<group object id>" }
}
```

A complete, runnable version is in [examples/minimal](examples/minimal). [examples/hub-spoke-udr](examples/hub-spoke-udr) shows a spoke cluster on your own subnet, with egress through a firewall.

### After `terraform apply`

1. **Sign in with Entra:** `az aks get-credentials -g <resource group> -n <cluster>`. `--admin` is refused, because there are no local accounts.
2. **Apply the IMDS rule before any workload.** Until you do, pods can reach the node's metadata endpoint and its identities:

   ```bash
   kubectl apply -f manifests/deny-imds.yaml
   ```

3. **Apply the baseline to each namespace you create.** It blocks incoming traffic and allows only outbound HTTPS and DNS. Never apply it with `-R` or without `-n`: it names no namespace, so it lands in whichever one is current.

   ```bash
   kubectl apply -n <namespace> -f manifests/namespace-baseline/
   ```

Why these are `kubectl` steps and not Terraform: [ADR 002](docs/adr/002-in-cluster-objects-outside-terraform.md).

### Who can sign in

Nobody, until you grant it. `cluster_admin_groups` gives each group **Azure Kubernetes Service RBAC Cluster Admin** on the cluster. Without it, grant a data role yourself. Owner alone is refused by the cluster's authorization webhook.

```bash
az role assignment create --role "Azure Kubernetes Service RBAC Cluster Admin" --assignee <user or group object id> --scope <cluster resource id>
```

### Break-glass

With local accounts off, the only way back in after losing Entra sign-in is to re-enable local accounts by hand (`az aks update --enable-local-accounts`), sign in with `--admin`, then turn them off again and rotate the certificates. Microsoft's guidance: [Manage local accounts with AKS-managed Microsoft Entra integration](https://learn.microsoft.com/azure/aks/manage-local-accounts-managed-azure-ad).

The module has no switch for this on purpose: a switch is what an attacker would flip. Plan your own break-glass instead, for example an emergency Entra group that holds the admin role and is watched closely.

## v0.2 options

Both are off by default. Leaving them out gives exactly v0.1's cluster.

### Private API server

**You need a network path into the VNet before `kubectl` works,** including to apply `manifests/`. That could be a VPN, ExpressRoute, peering, Azure Bastion, or a VM or runner in the VNet. The module doesn't create one: it belongs to your network. `terraform apply` doesn't need it.

```hcl
  private_cluster  = {}                     # private_dns_zone_id defaults to "System"
  vnet_subnet_id   = azurerm_subnet.nodes.id
  cluster_identity = { id = azurerm_user_assigned_identity.aks.id }
  # no api_server_authorized_ip_ranges: refused for a private cluster
```

A private cluster requires your own subnet and your own identity. Grant the identity Network Contributor on the subnet and on the VNet (for the private DNS zone link) before the cluster is created. Choosing private or public happens at creation: switching later rebuilds the cluster. Details: [interface.md](docs/interface.md) and [ADR 005](docs/adr/005-private-api-server.md).

### Pod subnet (flat pod networking)

```hcl
  vnet_subnet_id = azurerm_subnet.nodes.id
  pod_subnet_id  = azurerm_subnet.pods.id
```

Pods get real VNet addresses, so firewalls, NSGs and flow logs can see which pod made a connection. Every pod uses an address, so size the subnet for nodes × `max_pods` plus room for upgrades.

**Declare the delegation AKS adds to the pod subnet.** Once the cluster exists, AKS delegates the pod subnet to itself. If your `azurerm_subnet` doesn't say so, every later plan tries to remove the delegation:

```hcl
resource "azurerm_subnet" "pods" {
  # name, resource_group_name, virtual_network_name, address_prefixes ...

  delegation {
    name = "aks-delegation"
    service_delegation {
      name    = "Microsoft.ContainerService/managedClusters"
      actions = ["Microsoft.Network/virtualNetworks/subnets/join/action"]
    }
  }
}
```

The node subnet stays undelegated. Why a pod subnet is opt-in and overlay stays the default: [ADR 004](docs/adr/004-flat-pod-networking.md).

## For production

The defaults are the cheapest that work, which suits labs and tests. For production:

- `sku_tier = "Standard"` for the uptime SLA.
- Three nodes across zones: `default_node_pool = { node_count = 3, zones = ["1", "2", "3"] }`.
- `diagnostic_settings` to your Log Analytics workspace, with [`modules/workspace-audit-filter`](modules/workspace-audit-filter) on that workspace. Without the filter, `kube-audit-admin` can fill a small workspace's daily cap in hours.
- `security_alerts` with an action group.
- Pass your own `cluster_identity`, so it holds its subnet rights before the cluster exists and whoever runs Terraform needs no rights on the network.

## Requirements

- Terraform `>= 1.9`: validations that read other inputs need it.
- `hashicorp/azurerm` `>= 5.13, < 6.0`.
- Linux nodes only. Cilium is Linux-only, and the IMDS rule is a Cilium policy.
- The subscription's resource providers registered: azurerm 5 registers none by default. The list is in [tests/integration/README.md](tests/integration/README.md#before-you-start).

## Tests

- **Offline, on every push and pull request:** `terraform test` with a mock provider (70 tests), plus fmt, validate on Terraform 1.9 and the current version, tflint, checkov and gitleaks. CI holds no Azure credentials ([ADR 003](docs/adr/003-testing-strategy.md)).
- **On real Azure, by hand, before each release:** three integration setups in [tests/integration/](tests/integration/README.md). Results, failures included, are in [CHANGELOG.md](CHANGELOG.md).

## License

[MIT](LICENSE)
