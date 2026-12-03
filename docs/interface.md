# Interface

Every input and output of the root module and both submodules, with the reason for each default. This is the contract phase 2 builds and `tests/` checks. Context: [DESIGN.md](../DESIGN.md), [ADR 001](adr/001-secure-by-default.md).

How to read it:

- **Required** inputs have no default. The module can't pick a safe value for you.
- A validation runs at plan time, so a bad value fails before anything in Azure changes. Validations that read another input need Terraform 1.9.
- Anything that weakens a protection is an input with a visible value in your code ([ADR 001](adr/001-secure-by-default.md)). Settings that are always on have no input at all.

## Root module

### Required inputs

| Name | Type | Validation | Why it's required |
| --- | --- | --- | --- |
| `name` | `string` | 1–63 characters; letters, digits, `-` and `_`; starts and ends with a letter or digit (AKS's rule) | Names are yours, not the module's |
| `resource_group_name` | `string` | — | The module creates no resource group: it lives where your platform puts it |
| `location` | `string` | — | The region is yours. The module doesn't read it from the resource group, so a plan never needs a lookup |
| `kubernetes_version` | `string` | `^1\.[0-9]+(\.[0-9]+)?$`: a minor (`1.36`) or a patch (`1.36.5`) | A default would age into an unsupported version. Pin the minor: AKS takes the newest patch at creation, and nothing upgrades unless this value (or an upgrade channel) changes it. Changing it is an upgrade, one minor at a time |

### API server access: public with IP ranges, or private (v0.2)

Pass **exactly one** of these. The module refuses both, and it refuses neither.

| Name | Type | Default | Validation | Why |
| --- | --- | --- | --- | --- |
| `api_server_authorized_ip_ranges` | `list(string)`, **sensitive** | `null` | **Public cluster (`private_cluster` null): required**, at least one entry, each a valid CIDR, no `/0` prefix. **Private cluster: refused** (null or empty only) | The public API server answers direct connections only from these ranges. **They don't limit run command**, which is off by default (`run_command_enabled`). An empty list in AKS means "no restriction", so for a public cluster the module refuses it rather than let an empty value open the door. Sensitive so plans print `(sensitive value)` instead of your home IP. With `userDefinedRouting`, include the firewall's public IP: nodes reach the API server through it. A private cluster can't use ranges at all (Microsoft: they "only apply to the public API server") |
| `private_cluster` | `object({ private_dns_zone_id = optional(string, "System") })` | `null` (public) | `private_dns_zone_id` is `"System"` or a private DNS zone resource ID named `privatelink.<region>.azmk8s.io` or `<subzone>.privatelink.<region>.azmk8s.io`; `"None"` refused. **Requires `vnet_subnet_id` and `cluster_identity`** (cross-input) | **Off unless passed.** The API server gets a private endpoint in the node subnet and **no public endpoint or public DNS name** (`private_cluster_public_fqdn_enabled` is always false). `"System"`: AKS creates the zone in the node resource group and links it to your VNet. Your own zone: you create it, link it to the networks that must resolve it, and grant the cluster identity **Private DNS Zone Contributor** on it. Either way the identity needs `virtualNetworks/join/action` on the VNet for the zone link, which is why a passed identity is required: the module won't grant roles beyond a subnet. **You need a network path before `kubectl` works**, including for `manifests/`: VPN, ExpressRoute, peering, Bastion, or a VM or runner in the VNet. `terraform apply` doesn't need it. Custom DNS servers must forward the zone to `168.63.129.16`. **Create-time only: switching between public and private rebuilds the cluster.** Don't modify or delete the private endpoint: the cluster stops working. Why classic Private Link and not API Server VNet Integration: [ADR 005](adr/005-private-api-server.md) |

### Optional inputs: cluster

| Name | Type | Default | Validation | Why this default |
| --- | --- | --- | --- | --- |
| `dns_prefix` | `string` | `null` → `name`, with `_` as `-`, cut to 54 characters | 1–54 characters, letters, digits and `-`, starts and ends with a letter or digit | Usually the same as the name. Create-time only |
| `run_command_enabled` | `bool` | `false` | `null` means `false` | **Off by default, switchable.** Azure's own default is on. Run command (`az aks command invoke`) runs `kubectl` and `helm` from a pod in the cluster. The request goes through the Azure API, so **`api_server_authorized_ip_ranges` doesn't limit it**. If you turn it on, limit who holds the two Azure actions it needs: `Microsoft.ContainerService/managedClusters/runcommand/action` and `Microsoft.ContainerService/managedClusters/commandResults/read` ([Microsoft Learn](https://learn.microsoft.com/azure/aks/access-private-cluster)) |
| `sku_tier` | `string` | `"Free"` | `Free`, `Standard` or `Premium` | Free costs nothing and suits labs and tests. Production should pass `Standard` for the uptime SLA (the README says so) |
| `node_resource_group_name` | `string` | `null` → AKS's `MC_…` name | — | Create-time only. Set it when a policy needs a stable name to exempt or target |
| `tags` | `map(string)` | `{}` | — | Applied to the cluster **and** the node pool (cluster tags don't reach node pools), and to everything else the module creates |
| `automatic_upgrade_channel` | `string` | `null` (off) | `null`, `patch`, `stable`, `rapid` or `node-image` | Off, so the version changes only when you change it. `patch` is a sensible opt-in alongside a minor pin |
| `node_os_upgrade_channel` | `string` | `"NodeImage"` | `None`, `Unmanaged`, `SecurityPatch` or `NodeImage` | AKS's implicit default, written out so the code says what the nodes do: weekly node images with OS security fixes |

### Optional inputs: node pool

| Name | Type | Default | Validation | Why this default |
| --- | --- | --- | --- | --- |
| `default_node_pool` | `object({ name = optional(string, "system"), vm_size = optional(string, "Standard_D2as_v6"), node_count = optional(number, 1), os_disk_type = optional(string, "Managed"), os_disk_size_gb = optional(number, 64), max_pods = optional(number, 110), zones = optional(list(string), []), max_surge = optional(string, "10%") })` | `{}` (all field defaults) | `name`: lowercase letter then letters/digits, at most 12, not `tmp`. `node_count` ≥ 1. `os_disk_type`: `Managed` or `Ephemeral`. `os_disk_size_gb` 30–2048 | The system pool. `D2as_v6` (2 vCPU, 8 GiB) is the smallest size proven here; AKS refuses B-series for system pools. One node is the cheapest that works; production wants 3 across zones (the README says so). The OS disk is set explicitly because the default (128 GB Premium for small sizes) **can't be resized after the pool exists**. `max_pods` 110 is upstream Kubernetes' default; with overlay it only caps pods per node. `tmp` is reserved for `temporary_name_for_rotation` |

### Optional inputs: network

| Name | Type | Default | Validation | Why this default |
| --- | --- | --- | --- | --- |
| `vnet_subnet_id` | `string` | `null` → AKS creates and manages a VNet in the node resource group | A subnet resource ID | The minimal path needs no network of your own. Pass a subnet to join an existing VNet. With overlay, the subnet holds only node addresses. With a private cluster, it also holds the API server's private endpoint |
| `pod_subnet_id` | `string` | `null` → overlay | A subnet resource ID. **Requires `vnet_subnet_id`**, must differ from it, and must be in the same VNet (checked when both IDs are known at plan time) | **Off unless passed (v0.2).** Set, pods get real VNet addresses from this subnet (Azure CNI Pod Subnet, dynamic IP allocation). Firewalls, NSGs and flow logs then see which pod made a connection, not just the node. The cost: every pod uses a VNet address. Size the subnet for nodes × `max_pods` plus room for upgrades (Microsoft supports up to `/16`). `network.pod_cidr` isn't used. The cluster identity needs rights on this subnet too (below). **Declare the delegation AKS adds:** once the cluster exists, AKS delegates this subnet to itself (`aks-delegation`, service `Microsoft.ContainerService/managedClusters`, action `Microsoft.Network/virtualNetworks/subnets/join/action`). Put the same `delegation` block on your `azurerm_subnet`, or every later plan tries to remove it. The node subnet must stay undelegated. Example: `tests/integration/private-flat/main.tf`. **Create-time only:** switching an existing cluster between overlay and a pod subnet isn't supported in place. Why: [ADR 004](adr/004-flat-pod-networking.md) |
| `network` | `object({ pod_cidr = optional(string, "10.244.0.0/16"), service_cidr = optional(string, "10.0.0.0/16"), dns_service_ip = optional(string, "10.0.0.10") })` | `{}` | Each CIDR valid; `dns_service_ip` inside `service_cidr` | AKS's own defaults, written out. Change them when they overlap a network your cluster must reach (peered VNets, on-premises). Create-time only |
| `outbound_type` | `string` | `"loadBalancer"` | `loadBalancer` or `userDefinedRouting`. **`userDefinedRouting` requires `vnet_subnet_id`** (cross-input) | `loadBalancer` works anywhere: AKS adds a public IP for egress. `userDefinedRouting` sends egress along your subnet's route table (typically to a hub firewall) and creates no public IP. The subnet's route table must already send `0.0.0.0/0` somewhere, and the firewall must allow AKS's required outbound names, or nodes never register |

Fixed, with no input: `network_plugin = "azure"`, `network_data_plane = "cilium"`, `network_policy = "cilium"`, `load_balancer_sku = "standard"`. `network_plugin_mode = "overlay"` unless `pod_subnet_id` is passed. Why Cilium is fixed: [ADR 001](adr/001-secure-by-default.md). Why overlay is the default: pods use a private range, so any VNet works without planning pod addresses; a pod subnet is the opt-in for networks that need to see pods ([ADR 004](adr/004-flat-pod-networking.md)).

### Optional inputs: identity

| Name | Type | Default | Validation | Why this default |
| --- | --- | --- | --- | --- |
| `cluster_identity` | `object({ id = string })` | `null` → the module creates a user-assigned identity | `id` is a user-assigned identity resource ID; a null `id` is refused | **Recommended: pass your own** (DESIGN §6 Q1). Then it exists, with its subnet rights, before the cluster, and whoever runs this module needs no rights on the network. Your identity needs `subnets/read` and `subnets/join/action` on the node subnet; with a route table in another resource group, also `routeTables/routes/read` and `write` (Microsoft Learn, "AKS service permissions reference"). With `pod_subnet_id`, the same rights on the pod subnet (Microsoft documents Network Contributor on both). With `private_cluster`, also `virtualNetworks/join/action` on the VNet for the private DNS zone link, and Private DNS Zone Contributor on your own zone if you pass one. **Required with `private_cluster`.** The module grants it nothing. **An object, so the identity can be created in the same configuration:** the module must know at plan time whether to create one. The object is known not to be null even while its `id` is still unknown; a plain ID string isn't |
| `cluster_identity_subnet_role` | `string` | `"Network Contributor"` | A built-in role name, or a role definition ID starting with `/` | Used only when the module creates the identity **and** `vnet_subnet_id` is set: the role it grants on that one subnet, and on `pod_subnet_id` too when that's passed. Network Contributor is what Microsoft documents; it can do more than AKS needs, so pass a custom role holding just the actions above if you have one. Granting needs `roleAssignments/write` on the subnet. Microsoft notes a new grant can take time to reach AKS, so a first create may fail and succeed on re-apply; BYO avoids that |

When the module creates the identity and `vnet_subnet_id` (or `pod_subnet_id`) is passed, each subnet ID must be known at plan time (a subnet created in the same apply isn't): Terraform has to know whether to create the role assignment. A passed identity has no such limit. Created identities live in `resource_group_name`. Remember that anyone with Contributor there can add a federated credential to them and act as them.

### Optional inputs: add-ons, logs, alerts, access

| Name | Type | Default | Validation | Why this default |
| --- | --- | --- | --- | --- |
| `key_vault_secrets_provider` | `object({ enabled = optional(bool, true), secret_rotation_enabled = optional(bool, true), secret_rotation_interval = optional(string, "2m") })` | `{}` (on, rotation every 2 minutes) | Interval matches `^[0-9]+[sm]$` | **Default on, switchable.** Pods mount secrets as files with no secret of their own (via workload identity). 2 minutes is AKS's default, written out: a new secret version showed in the file in under 2 minutes in testing. AKS also attaches an identity for this add-on to the nodes: grant it nothing (output below) |
| `diagnostic_settings` | `object({ log_analytics_workspace_id = string, name = optional(string, "aks-control-plane"), categories = optional(list(string), ["kube-audit-admin", "guard"]) })` | `null` (no logs sent) | Workspace ID shaped like a Log Analytics workspace resource ID; `categories` not empty; **never `kube-audit`** | **Off unless passed:** the module can't invent a workspace. `kube-audit-admin` records changes (create, update, patch, delete) with who did it, but not a normal `kubectl exec` ([below](#exec-attach-and-port-forward)); `guard` records Entra sign-ins and Azure RBAC decisions. `kube-audit` adds every read and is the expensive one, so the module refuses it; if you truly need reads, add your own diagnostic setting beside the module. Always sent to resource-specific tables (`AKSAuditAdmin`, `AKSControlPlane`). **Cost warning:** `kube-audit-admin` measured 33–38 MB/hour on idle one-node clusters, mostly lease renewals and AKS re-patching its own add-ons. Put [`modules/workspace-audit-filter`](#modulesworkspace-audit-filter) on the workspace first (about 0.6 MB/hour after it) |
| `security_alerts` | `object({ action_group_id = string, evaluation_frequency = optional(string, "PT15M"), window_duration = optional(string, "PT30M"), mute_duration = optional(string, "PT30M") })` | `null` (no alerts) | Action group ID shaped like one; durations ISO 8601 (`PT15M`, `PT1H`, `P1D`). **Requires `diagnostic_settings` with `kube-audit-admin`** (cross-input): without it the alerts would watch an empty table | **Off unless passed.** Two log search alerts on the diagnostic workspace: **(1)** exec, attach or port-forward into a pod **over SPDY only**: it doesn't see a normal `kubectl exec` ([below](#exec-attach-and-port-forward)); **(2)** a Role, ClusterRole or binding created, changed or deleted, refused attempts included, by anyone except `system:*`, `aksService` and `masterclient` (AKS's own clients patch RBAC objects about 12 times a minute). The rhythm (look back 30 minutes every 15, then mute 30) covers logs arriving 5–10 minutes late without emailing twice. A GitOps controller is a `system:serviceaccount:` user, so its RBAC changes are excluded too |
| `cluster_admin_groups` | `map(string)`: label => group object ID, for example `{ admins = "<object id>" }` | `{}` | Labels 1–64 letters, digits, `-`, `_`; each value a GUID | **Off unless passed.** Each group gets **Azure Kubernetes Service RBAC Cluster Admin** at cluster scope, judged by the Azure RBAC webhook and visible on the cluster's IAM page. **Not** AKS's `admin_group_object_ids`, which the module never sets: that creates a `cluster-admin` binding only `kubectl` can see. **A map, so IDs can stay sensitive:** `for_each` keys become resource addresses, which every plan prints, and Terraform refuses to build them from a sensitive value. The label is the key (`cluster_admins["admins"]`), so the ID never appears in an address. You can mark one ID or the whole map sensitive; **labels are always shown**, so keep secrets out of them. Labels must be known at plan time; IDs needn't be (a group created in the same configuration works) |

### Outputs

| Name | Sensitive | What it is |
| --- | --- | --- |
| `id` | no | Cluster resource ID |
| `name` | no | Cluster name |
| `fqdn` | no | The public API server's name. It accepts direct connections only from the authorized ranges, which don't limit run command. Empty for a private cluster, which has no public name |
| `private_fqdn` | no | The private API server's name (v0.2). It resolves only through the private DNS zone, on networks linked to it. `null` for a public cluster |
| `node_resource_group` | no | The resource group AKS created and owns |
| `oidc_issuer_url` | **yes** | The issuer `modules/workload-identity` trusts. It contains the tenant ID |
| `kubelet_identity` | no | `{ object_id, client_id }`. For grants like `AcrPull`. Any pod that reaches IMDS gets this identity's token, which is why `manifests/` closes IMDS to pods |
| `cluster_identity` | no | `{ id, principal_id }` of the identity in use, passed or created |
| `key_vault_secrets_provider_identity` | no | `{ object_id, client_id }` of the add-on's node identity, or `null` when off. Shown so you can confirm it holds **no** role: workloads use workload identity instead |
| `diagnostic_setting_id` | no | `null` when off |
| `security_alert_ids` | no | Map of alert key (`pod-exec`, `rbac-change`) → ID; empty when off |

**No `kube_config` or `kube_admin_config` output, on purpose.** Local accounts are off, so there's no admin credential to give. People run `az aks get-credentials` and sign in with Entra.

### Exec, attach and port-forward

**The pod-exec alert doesn't see a normal `kubectl exec`. Don't rely on it to detect sessions.**

- **Why:** since 1.31, `kubectl` opens exec, attach and port-forward over WebSockets by default ([Kubernetes blog](https://kubernetes.io/blog/2024/08/20/websockets-transition/)). A WebSocket connection starts as an HTTP `GET`, audited as verb `get`, and `kube-audit-admin` [leaves out `get` and `list`](https://learn.microsoft.com/azure/azure-monitor/reference/tables/aksauditadmin). A SPDY session starts as a `POST`, audited as `create`.
- **What it does see:** clients that still use SPDY, and attempts `kubectl` retried over SPDY because the WebSocket connection failed.
- **How it was checked:** on a cluster built with this module (Kubernetes 1.36.5, `kubectl` 1.36.1), an exec over SPDY (`KUBECTL_REMOTE_COMMAND_WEBSOCKETS=false`) was recorded and a default one wasn't. Only exec was run; attach and port-forward follow from the same protocol change.

**The dependable control is who may do it.** The module creates no role for this: defining one needs rights most callers don't give a module.

- **Exec:** Azure RBAC checks the data action `Microsoft.ContainerService/managedClusters/pods/exec/action`. For daily work, use a custom role that leaves it out, and keep a role that has it for break-glass.
- **Leaving it out doesn't block attach or port-forward.** The [webhook's open-source code](https://github.com/kubeguard/guard/blob/master/authz/providers/azure/rbac/checkaccessreqhelper.go) checks those as `pods/read` (WebSocket) or `pods/write` (SPDY). From Kubernetes 1.35, the API server also requires `create` for WebSocket sessions (feature gate `AuthorizePodWebsocketUpgradeCreatePermission`, beta, on by default), which maps to `pods/write`. **Before 1.35, `pods/read` can be enough.** This comes from the source code and the Kubernetes documentation; it hasn't been tested on AKS.
- **Permissions add up.** Leaving an action out (or listing it in `NotDataActions`) denies nothing. Another Azure role assignment, at any scope, or a Kubernetes RBAC binding can still allow it. Every group in `cluster_admin_groups` can always exec.
- **Anyone who can create pods doesn't need exec.** They can run a pod as any service account in that namespace, and use whatever identity it has.

## modules/workload-identity

One user-assigned identity that pods in named service accounts act as, through workload identity.

| Name | Type | Default | Validation | Why |
| --- | --- | --- | --- | --- |
| `name` | `string` | required | 3–128 characters | The identity's name |
| `resource_group_name` | `string` | required | — | Where the identity lives. Contributor there can add credentials to it |
| `location` | `string` | required | — | — |
| `oidc_issuer_url` | `string`, **sensitive** | required | Starts with `https://` | The cluster's issuer (root output). Contains the tenant ID. Changes when the cluster is rebuilt, so keep this module in the same configuration as the cluster |
| `service_accounts` | `list(object({ namespace = string, name = string }))` | required | 1–20 entries (Entra's limit per identity); Kubernetes name rules | One federated credential each, subject `system:serviceaccount:<namespace>:<name>`. Entra accepts a token only when issuer, subject and audience all match exactly. Another service account, or the same names on another cluster, gets nothing |
| `audience` | `string` | `"api://AzureADTokenExchange"` | — | The audience Entra expects for workload identity |
| `tags` | `map(string)` | `{}` | — | — |

**Outputs:** `id`, `principal_id`, `client_id` (**sensitive**, goes in the service account's `azure.workload.identity/client-id` annotation), `federated_credential_ids`.

**No role assignments, on purpose.** Only the caller knows what the identity should reach and at which scope. Grant the narrowest role on the narrowest scope (for example Key Vault Secrets User on one vault).

## modules/workspace-audit-filter

A `WorkspaceTransforms` data collection rule that filters `AKSAuditAdmin` before it's stored, billed or counted against a daily cap.

| Name | Type | Default | Validation | Why |
| --- | --- | --- | --- | --- |
| `name` | `string` | required | — | — |
| `resource_group_name` | `string` | required | — | — |
| `location` | `string` | required | — | Must be the workspace's region |
| `log_analytics_workspace_id` | `string` | required | Workspace resource ID shape | The destination, which must already exist. If it's in the same configuration, use two applies (below) and build the ID from names (`/subscriptions/…/workspaces/<name>`): the rule needs the workspace's ID and the workspace needs the rule's, so referencing both resources makes a cycle |
| `platform_users` | `list(string)` | `["aksService", "masterclient"]` | Letters, digits and `: . _ @ -` only: each name is written into the query in quotes | AKS's own control-plane clients. Together with non-service-account `system:*` users and `kube-system` service accounts, they're "the platform" |
| `tags` | `map(string)` | `{}` | — | — |
| `destroy_wait_seconds` | `number` | `120` | Whole number, 0 to 1800 | Seconds Terraform waits on destroy between removing the workspace (or its link) and deleting the rule. See **Destroying**, below. `0` turns it off |

**What the filter does:** drops lease renewals; drops everything else the platform does to itself, **except** the exec/attach/port-forward rows that reach it (SPDY only, [above](#exec-attach-and-port-forward)) and RBAC changes, which it keeps without request and response bodies (who, what, when is enough); keeps everything people and workload service accounts do, with bodies. Measured twice, on idle one-node clusters:

| Measurement | Without the filter | With the filter |
| --- | --- | --- |
| First cluster, per 5 minutes | About 1,675 rows, 3.2 MB (about 38 MB/hour) | About 61 rows, 51 KB (about 0.6 MB/hour) |
| [Integration test 2](../tests/integration/README.md#test-2-everything-else), one full hour each | 20,166 rows, 33.26 MB | 739 rows, 0.63 MB (about 98% less data) |

**Written in the KQL subset transformations accept:** `iif`, not `iff`; `!startswith`, not `not()`; `parse_json('null')`, not dynamic literals. Azure rejects anything else with only `InvalidPayload`, and a dry run in Logs proves the logic, not the syntax. `terraform test` checks the query file for the unsupported forms.

**Outputs:** `data_collection_rule_id` (link the workspace with this; it carries the destroy wait), `transform_kql` (the query, for workspaces that already have a workspace rule).

**Destroying: why there's a wait.** Without one, Azure refused the rule's `DELETE` in 5 of 10 test destroys with `Data collection rule has been modified before operation completed` (409). It always came straight after the workspace delete finished, and a retry a minute later always worked. Azure seems to update the rule in the background once its workspace or link is gone; the cause isn't proven. So the module waits `destroy_wait_seconds` (120 by default) before deleting the rule. This only works if the workspace's `data_collection_rule_id` comes from this module's output. The rule and the wait use `create_before_destroy`, so the rule is always deleted last:

| What you do | Order |
| --- | --- |
| Destroy everything | The workspace, the wait, the rule |
| Remove the filter, keep the workspace | Unlink the workspace, the wait, the rule. Without `create_before_destroy`, Terraform would delete the rule first, while the workspace still links to it |
| Rename the rule (it's replaced) | Create the new rule, relink the workspace, the wait, delete the old rule |

Only the first row is tested in Azure; the order of all three is checked offline. A destroy takes about 2 minutes longer, and creating isn't affected. Because of `create_before_destroy`, a change that replaces the rule while keeping its name and resource group (such as its region) would try to create it under the same name: give it a new name instead. The module needs the `hashicorp/time` provider.

**The caller attaches it.** The link is the workspace's own `data_collection_rule_id` property, which belongs to whoever owns the workspace, and a workspace has **one** workspace rule. If yours already has one, add `transform_kql` as another `data_flow` in it instead of using this module. Let it take effect (Microsoft states up to 30 minutes) before turning `kube-audit-admin` on.

**Workspace in the same configuration? Use two applies:** create the workspace first, then add this module and the workspace's link to it. [`tests/integration/full`](../tests/integration/full/main.tf) does this with `audit_filter_enabled`. It sends logs before the filter is on only so it can measure them. **Creating both in the first apply is untested.** Building the ID from names avoids the cycle, but it doesn't set the order, so Terraform may create the rule before its workspace exists.
