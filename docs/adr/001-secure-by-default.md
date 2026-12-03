# 001. Secure by default: what's always on, what's switchable, what's off unless passed

- Status: Accepted
- Date: 2026-11-27

## Context

A module's defaults become most people's settings: few callers read every input. An AKS cluster created with Azure's own defaults has a static admin certificate, an API server open to the internet, no network policy enforcement, and pods that can take tokens from the node's metadata endpoint. Each of those was found and closed, one at a time, on a real cluster before this module existed.

Some AKS settings can only be chosen at creation, and some can't be undone once on (Entra integration, the OIDC issuer, the Cilium data plane). Others work in place but trip the provider: azurerm 5.13 plans `network_policy` none → cilium as a **cluster replacement**, though AKS changes it in place. A module that starts weak and hardens later forces exactly those risky changes on its users.

Some protections need something the module can't invent: a workspace to send logs to, an action group to alert, the groups that should administer the cluster.

## Decision

Three tiers. **Turning any protection off must be a visible input in the caller's code, never a silent default or a side effect.**

### Always on (no input)

| Setting | Why |
| --- | --- |
| Entra ID sign-in + Azure RBAC (`azure_rbac_enabled = true`) | People are authorized by Azure role assignments: visible on the IAM page, recorded in the Activity Log. Kubernetes RBAC stays on underneath for AKS's own components. Can't be turned off once on |
| `local_account_disabled = true` | Otherwise AKS issues an admin certificate in `system:masters`, valid about two years, that skips both Entra and every RBAC check. Disabling stops new downloads; only `az aks rotate-certs` revokes ones already issued. Starting disabled means none ever exists. With local accounts on, azurerm also pulls that certificate into Terraform state on every refresh |
| OIDC issuer | The base of workload identity. Can't be turned off once on |
| Workload identity | Pods get Entra tokens for their own identity, with no secret stored anywhere |
| Cilium data plane and Cilium network policy, set at creation | Network policy is enforced (with the default engine a `NetworkPolicy` is accepted and silently ignored), and Cilium's cluster-wide deny rules close IMDS to pods ([ADR 002](002-in-cluster-objects-outside-terraform.md)). Set at creation because switching later would plan a replacement in azurerm 5.13. Consequence: Linux nodes only |
| Authorized IP ranges required for a public API server | An empty list means "open to everyone", so the module refuses it at plan time, along with any `/0` range. The ranges limit direct connections only, so run command is off by default (below). A private cluster (v0.2, below) has no public endpoint and can't use ranges, so there they're refused instead |
| No `kube_config` / `kube_admin_config` output | There's no admin credential to output, and a kubeconfig in module outputs ends up in the caller's state and logs |
| `admin_group_object_ids` never set | It makes AKS keep a `cluster-admin` ClusterRoleBinding that only `kubectl` can see: a second admin path beside Azure RBAC. Admin access is an Azure role assignment instead (below) |
| `temporary_name_for_rotation` set | When a change needs new nodes, AKS replaces the pool through a temporary one instead of the change failing |
| User-assigned cluster identity | Never system-assigned: it can't be granted rights before the cluster exists, and isn't supported on a BYO subnet with a route table |

### Default on, switchable

| Setting | Input | Why default on |
| --- | --- | --- |
| Key Vault secrets provider (CSI driver), rotation every 2 minutes | `key_vault_secrets_provider = { enabled = false }` | The secure way for pods to get secrets: mounted as files, fetched with the pod's own workload identity. Clusters with no secrets can switch it off, and the reason sits in their code |
| Run command off (`az aks command invoke`) | `run_command_enabled = true` turns it on | It runs `kubectl` and `helm` in the cluster through the Azure API, so the authorized IP ranges don't limit it. Azure and azurerm turn it on by default, so the module always sets it. Callers who need it can turn it on, and the choice sits in their code |

### Off unless passed

| Setting | Input | Why off |
| --- | --- | --- |
| Diagnostic settings: `kube-audit-admin` and `guard`, never `kube-audit` | `diagnostic_settings` (workspace ID) | The module can't invent a workspace. Defaults are the categories that catch changes and sign-ins; the expensive read-everything category is refused |
| Alerts for RBAC changes, and for exec/attach/port-forward over SPDY (not normal `kubectl` 1.31+ sessions) | `security_alerts` (action group ID) | Needs an action group and the audit logs; refused at plan time without them |
| Admin group role assignments | `cluster_admin_groups` | Who administers the cluster is the caller's decision; group IDs are theirs |
| Private API server, no public endpoint or name (v0.2) | `private_cluster` | Stronger than the default, but it only works with a network path into the VNet, which the module can't create. Off, the minimal call still works from anywhere ([ADR 005](005-private-api-server.md)) |
| Pod subnet: pods on VNet addresses (v0.2) | `pod_subnet_id` | Not weaker or stronger, but it needs a second subnet and address planning only the caller can do. Overlay works in any VNet ([ADR 004](004-flat-pod-networking.md)) |

## Consequences

- **The minimal call is still secure:** name, resource group, location, Kubernetes version and authorized ranges (or `private_cluster`) give a cluster with Entra-only sign-in, no admin certificate, enforced network policy, workload identity and run command off.
- **Nobody can sign in until access is granted.** With no admin groups passed, someone must hold an Azure RBAC data role on the cluster. Owner alone is refused by the webhook. The README shows the role assignment.
- **Break-glass needs a plan.** With local accounts off, losing Entra sign-in means re-enabling them by hand. The README links Microsoft's guidance; the module doesn't offer a switch, because a switch is what an attacker would flip.
- **One-way choices** (Entra, OIDC, Cilium) can't be reversed on an existing cluster. Callers who need Windows nodes or the default data plane should not use this module.
- **The IMDS block isn't in Terraform** ([ADR 002](002-in-cluster-objects-outside-terraform.md)): the cluster exists without it until `manifests/` is applied.
- **Weakening is greppable.** Every weaker choice is a named input (`key_vault_secrets_provider.enabled = false`, `run_command_enabled = true`, `outbound_type`, an extra authorized range), so review and policy-as-code can find it.

## Alternatives considered

- **Azure's defaults, with hardening as opt-in inputs:** the most flexible, and the most common outcome would be a weak cluster. Also pushes the create-time and one-way settings to a risky later change.
- **A `secure = false` master switch:** one flag that hides which protections it removes. Rejected for the same reason as silent defaults.
- **Every protection switchable:** more inputs, and switches for things that can't be undone (Entra, OIDC) or shouldn't exist (local accounts). The always-on list is exactly the settings with no good reason to be off.
- **Logs and alerts on by default:** impossible without a workspace and action group, and creating them inside the module would duplicate what every platform already has.
