# DESIGN — aks-infra-sec-module

> Design brief, not an implementation plan. It captures the *what* and the *why*; the *how* is phase 2.
> Detail lives next to it: [docs/interface.md](docs/interface.md) (every input and output) and [docs/adr/](docs/adr/) (the decisions this design rests on).

**Status:** v0.1 agreed (2026-11-27); v0.2 proposed (2026-12-03)
**Last updated:** 2026-12-03 (v0.2 design: pod subnet and private cluster)
**Author:** Darwin

---

## 1. Problem & goal

I run a hardened AKS cluster from a private repo. Every setting in it was learned the hard way: measured, broken, and fixed against a real cluster. None of that is reusable, because it's wired to one platform's names, policies and network. This repo turns those lessons into a **public, reusable Terraform module** that creates an AKS cluster which is secure the moment it exists. Anyone who wants to turn a protection off has to say so in an input they can see.

**Done (v0.1) when:** the module, its two submodules and two examples pass `terraform test` with mock providers in public CI; an integration run in my own subscription builds the minimal example, applies `manifests/`, and proves the protections (Entra-only sign-in, run command refused, IMDS blocked for pods, audit rows arriving); and it's published with a README that says when to use Microsoft's module instead.

**Done (v0.2) when:** both new inputs ([ADR 004](docs/adr/004-flat-pod-networking.md), [ADR 005](docs/adr/005-private-api-server.md)) and their refusals pass `terraform test` with mock providers; every v0.1 example still plans with no change; an integration run builds one cluster with a pod subnet **and** a private API server, and proves pods get pod subnet addresses, the API server has no public name and answers only through the network path, the manifests still hold, run command is refused, and the destroy finishes in one run. v0.1 and v0.2 are tagged separately (`v0.1.0`, then `v0.2.0`) and published together (Darwin, 2026-12-03).

## 2. Scope

**In scope: v0.1**
- Root module (standard module structure): one `azurerm_kubernetes_cluster` with its system node pool, the cluster identity when none is passed, optional diagnostic settings, optional security alerts, optional admin-group role assignments
- `modules/workload-identity/`: a user-assigned identity and its federated credential(s) for named service accounts
- `modules/workspace-audit-filter/`: a `WorkspaceTransforms` data collection rule that filters `AKSAuditAdmin` before storage, with a wait on destroy so Azure doesn't refuse the rule's delete (the 409 from integration test 2)
- `manifests/`: the cluster-wide IMDS deny rule and a per-namespace baseline policy, applied after the cluster exists ([ADR 002](docs/adr/002-in-cluster-objects-outside-terraform.md))
- `examples/minimal/` (load-balancer outbound) and `examples/hub-spoke-udr/` (bring-your-own subnet, egress through a firewall)
- `tests/*.tftest.hcl` with mock providers; integration tests run by hand ([ADR 003](docs/adr/003-testing-strategy.md))

**In scope: v0.2** (both opt-in; leaving them out keeps v0.1's behaviour exactly)
- **Flat pod networking:** an optional `pod_subnet_id`. Pods get VNet addresses (Azure CNI Pod Subnet, dynamic IP allocation) instead of overlay addresses ([ADR 004](docs/adr/004-flat-pod-networking.md))
- **Private API server:** an optional `private_cluster`. A classic private cluster, with no public endpoint or public name, reachable only from your own network. Authorized IP ranges become required for public clusters only ([ADR 005](docs/adr/005-private-api-server.md))
- A third integration setup that tests both on one cluster, plus a network path into it for the test only

**Out of scope** (consumers add these beside the module)
- User node pools, Windows nodes (impossible anyway: Cilium is Linux-only), node auto-provisioning
- API Server VNet Integration. Microsoft recommends it, but its documented block on v4-and-later node VM sizes (the default here is a v6) and its one-way switch keep it out of v0.2 ([ADR 005](docs/adr/005-private-api-server.md))
- The network path into a private cluster (VPN, Bastion, jump host, peering): it belongs to your network, not the cluster
- NAT gateway outbound types
- Azure CNI Pod Subnet with static block allocation, and Azure CNI Node Subnet (legacy) ([ADR 004](docs/adr/004-flat-pod-networking.md))
- Ingress controllers, service mesh, Advanced Container Networking Services
- Azure Policy add-on, Container Insights, Defender for Containers, ACR
- Key Vault itself. The module enables the CSI driver; vaults belong to the workloads. A Key Vault alert written against such a vault must exclude `CertificateContactsGet` 403s: every `terraform plan` refreshes the vault, azurerm asks for its certificate contacts, and an identity without certificate rights is refused
- Settings azurerm can't express yet (node SSH off, node resource group lockdown); they would need `azapi`
- The changes that move my private repo to this module. They're made in that repo, not here. **This reverses part of Option A:** the module was still built fresh, but adopting it was originally optional. The phase 3 test rebuilt my own cluster with the module, so the private repo is moving to it and will pin a release tag

## 3. Stack & why

| Layer | Choice | Why this over the alternative |
|---|---|---|
| IaC | Terraform `>= 1.9` | 1.9 is the first version where a variable's validation can read other variables. The module needs that to refuse bad combinations at plan time (UDR without a subnet, alerts without audit logs). Verified 2026-11-27 against HashiCorp's 1.9 announcement |
| Provider | `hashicorp/azurerm` `>= 5.13, < 6.0` | 5.13 is the version proven against a real cluster with every setting here; nothing older in 5.x is tested. 6.0 may break arguments, so it's excluded until tested. Latest on 2026-11-27: **5.15.0**, inside the range |
| Data plane | Azure CNI **powered by Cilium**, policy Cilium, set at creation. **Overlay by default; a pod subnet when passed (v0.2)** | eBPF enforcement of network policy, plus Cilium's cluster-wide deny rules (the IMDS block). Set at creation because azurerm 5.13 plans a later `network_policy` none → cilium as a **cluster replacement**, though AKS does it in place. Overlay works in any VNet without planning pod addresses and is Microsoft's recommended default; a pod subnet lets firewalls and NSGs see which pod connected, at the cost of a VNet address per pod ([ADR 004](docs/adr/004-flat-pod-networking.md)) |
| API server access | **Public with required authorized IP ranges** by default; **classic private cluster** when passed (v0.2) | Public works from anywhere with no network of your own. Private removes the public endpoint and name entirely, for clusters that should answer only on your own network. Classic Private Link over API Server VNet Integration for now ([ADR 005](docs/adr/005-private-api-server.md)) |
| Sign-in | Entra ID + Azure RBAC, local accounts off | People are authorized by Azure role assignments, visible on the IAM page. No static admin certificate exists to leak |
| Outbound | **Recommended:** default `loadBalancer`, `userDefinedRouting` as an input | The default works anywhere; UDR is the enterprise hub-spoke pattern and needs a subnet whose route table sends `0.0.0.0/0` to a firewall. The module refuses UDR without a subnet |
| Cluster identity | **Recommended:** bring your own, or created by the module when none is passed | BYO is the clean path: the identity exists, with its subnet rights, before the cluster, and the person deploying needs no rights on the network. When none is passed, the module creates one and grants it a role on the node subnet (Network Contributor by default, the role Microsoft documents; a narrower custom role can be passed). Never system-assigned: it can't be granted anything before the cluster exists, and isn't supported on a BYO subnet with a route table |
| Tier | **Recommended:** default `Free` | Free costs nothing for a lab or a test. The README recommends `Standard` (uptime SLA) for production |
| Tests | `terraform test` + mock providers in CI; integration by hand | No cloud credentials in a public repo's CI ([ADR 003](docs/adr/003-testing-strategy.md)) |
| License | MIT | Short and permissive. The file itself is added in phase 4 |
| Distribution | GitHub only: callers use `source = "github.com/<owner>/aks-infra-sec-module?ref=<tag>"` | Anyone can use it without the Terraform Registry. A pinned tag is the version; the registry would also require a `terraform-azurerm-<name>` repo name (Darwin, 2026-11-27) |

**Why not just use Microsoft's module?** Azure Verified Modules has an AKS module (`Azure/avm-res-containerservice-managedcluster/azurerm`, v0.9.0 on 2026-11-27). It covers far more of AKS and is supported by Microsoft. This module is narrower on purpose: one opinionated, secure-by-default shape, with every default explained. The README gets a short "why this exists, and when to use AVM instead" section (AVM when you need breadth, Microsoft support, or a setting this module leaves out).

## 4. Architecture Diagram

```
 caller's root module
   module "aks" { source = "github.com/<owner>/aks-infra-sec-module?ref=v0.2.0" ... }
        │
        ▼
 ┌──────────────────────── root module ───────────────────────────────┐
 │ azurerm_kubernetes_cluster                                         │
 │   Entra + Azure RBAC · local accounts off · OIDC issuer            │
 │   workload identity · Cilium: overlay, or pod subnet (v0.2)        │
 │   API server: public + authorized IP ranges, or private (v0.2)     │
 │   Key Vault CSI driver (default on) · system node pool             │
 │   run command (default off)                                        │
 │ cluster identity (only if none passed) ──role──► node, pod subnets │
 │ role assignments: RBAC Cluster Admin ──► admin groups   (if passed)│
 │ diagnostic setting: kube-audit-admin, guard ──► workspace (if passed)
 │ 2 log search alerts: SPDY exec/attach/port-forward, RBAC change    │
 │                         ──► action group            (if passed)    │
 └────────────────────────────────────────────────────────────────────┘
        │ oidc_issuer_url                         │ AKSAuditAdmin rows
        ▼                                         ▼
 modules/workload-identity              caller's Log Analytics workspace
   user-assigned identity                 ▲ data_collection_rule_id (set by caller)
   federated credential(s)                │
   (caller grants its roles)       modules/workspace-audit-filter
                                     WorkspaceTransforms DCR: 33–38 → ~0.6 MB/h

 after apply, outside Terraform:  kubectl apply -f manifests/deny-imds.yaml
   CiliumClusterwideNetworkPolicy: no pod outside kube-system reaches 169.254.169.254
```

**Key flows**
1. **Create:** caller passes a resource group, a Kubernetes version, and either at least one authorized IP range (public) or `private_cluster` with its own subnet and identity (private). The module refuses an empty list for a public cluster, so there is no "public to everyone" API server, and refuses ranges on a private one, where they'd do nothing. The ranges limit direct connections only. Run command goes through the Azure API instead, so it's off by default either way.
2. **People sign in:** `kubectl` gets an Entra token through kubelogin. The Azure RBAC webhook checks the caller's role assignments (for example the admin groups' RBAC Cluster Admin). No admin kubeconfig exists, and the module outputs none.
3. **Pods reach Azure:** a pod's service account token, signed by the cluster's OIDC issuer, is swapped at Entra for a token of the workload identity whose federated credential matches issuer, subject and audience exactly. IMDS is closed to pods by the manifest, so the node's identities are out of reach.
4. **Audit:** `kube-audit-admin` (changes; not a normal `kubectl` exec, which is a WebSocket `get`, only a SPDY one) and `guard` (sign-in and RBAC decisions) go to the caller's workspace. The filter submodule drops lease renewals and platform housekeeping before storage. The alerts query what's left.

## 5. Constraints

- **Cost:** a module costs nothing; what it creates does. Defaults are the cheap ones (Free tier, one node, no paid add-ons). Two alerts cost about $0.50 a month each. **`kube-audit-admin` measured 33–38 MB/hour on idle one-node clusters**; through the filter it's about 0.6 MB/hour. Without the filter, it fills a small workspace's daily cap in hours. The interface says so next to the input.
- **Existing systems to fit:** none. The module must work in an empty subscription (minimal example) and in a hub-spoke landing zone (UDR example), and fit inside common policy sets (named node resource group available, tags on cluster **and** node pool, because cluster tags don't reach node pools).
- **Security / data boundary:**
  - Public repo: no tenant, subscription or client IDs, emails, employer details, or names from my private platform in any file, commit, PR or workflow log. Examples use placeholders. Scanned before every commit.
  - Nothing copied from my private repo. Its settings are rewritten generically from the lessons.
  - No Azure credentials in any workflow ([ADR 003](docs/adr/003-testing-strategy.md)).
  - **The public repo's own security** (designed now, applied in phase 4): a ruleset on `main` (pull request required, signed commits, linear history, required status checks, no force push or deletion); secret scanning with push protection; every action pinned to a full commit SHA with the version in a comment; `permissions: {}` at workflow level, `contents: read` per job; Dependabot for actions and the provider; outside contributors' workflow runs need approval.
- **Deadline / milestones:** none. Phases for v0.1: **1 design (this)** → 2 build (local) → 3 consumer test (rebuilt my own cluster) → 4 fixes, integration tests and publish → 5 verify. Then v0.2, before anything is published (Darwin, 2026-12-03): **A** decide → **B** design (ADR 004, ADR 005) → **C** build offline → **D** integration test on a real cluster → **E** review every file, then publish both tags.
