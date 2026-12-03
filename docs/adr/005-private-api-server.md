# 005. Private access: an optional classic private cluster; VNet Integration later

- Status: Proposed (v0.2)
- Date: 2026-12-03

## Context

In v0.1 the API server has a public endpoint, and the module **requires** authorized IP ranges, so it answers direct connections only from the addresses you list ([ADR 001](001-secure-by-default.md)). That's safe enough for many clusters. It still means the endpoint exists on the internet, and the protection depends on an IP list staying correct.

The goal for v0.2: an API server **reachable only from your own network** (the cluster's VNet and networks connected to it by VPN, ExpressRoute or peering), with no public endpoint at all.

AKS offers two ways to do it:

1. **Classic private cluster (Private Link).** The API server gets a private endpoint in the node subnet, and a private DNS zone resolves its name. That zone is AKS's own (`System`) or one you bring, named `privatelink.<region>.azmk8s.io` ([Microsoft Learn, "Create a private AKS cluster"](https://learn.microsoft.com/azure/aks/private-clusters)). It's been generally available for years and works with any node VM size.
2. **API Server VNet Integration.** The API server sits behind an internal load balancer in a delegated subnet of your VNet, at least `/28`. It can be public or private, and switched between the two later ([Microsoft Learn, "Use API Server VNet Integration"](https://learn.microsoft.com/azure/aks/api-server-vnet-integration)). Microsoft recommends it for both public and private clusters. The same page also says:
   - Turning it on for an existing cluster is one-way, and needs a manual restart.
   - It doesn't support VNet encryption, and **"clusters deployed on v4 or later AKS node SKUs … are blocked"**. The module's default VM size is `Standard_D2as_v6`.

Facts that apply to either way (from the same pages):

- **Authorized IP ranges only apply to a public API server.** A private cluster can't use them, so v0.1's "required" rule has to change.
- **Something must be able to reach the private endpoint:** a VM or runner in the VNet, a peered network, VPN or ExpressRoute, Azure Bastion, or `az aks command invoke`. Run command is off in this module by default, and it stays off.
- **Terraform itself doesn't need that path.** azurerm talks to Azure Resource Manager, not the API server, so `terraform apply` works from anywhere. **`kubectl apply -f manifests/` does need the path** ([ADR 002](002-in-cluster-objects-outside-terraform.md)).
- **AKS links the private DNS zone to the cluster's VNet.** Creating a VNet link needs `Microsoft.Network/virtualNetworks/join/action` on the VNet. Microsoft's custom-VNet private examples grant Network Contributor on the VNet. A zone you bring also needs **Private DNS Zone Contributor** for the cluster identity.
- **`privateDNSZone = none` with the public name turned off isn't supported.**
- **Classic private mode can't be turned on for an existing cluster** that doesn't use VNet Integration.
- azurerm 5.15.0 has `private_cluster_enabled`, `private_dns_zone_id`, `private_cluster_public_fqdn_enabled` and `api_server_access_profile.virtual_network_integration_enabled`. Checked offline against the provider's schema, 2026-12-03.

## Decision

- **One new optional input, `private_cluster`, default `null`.**
  - `null` keeps v0.1's public API server with required IP ranges. No current caller's plan changes.
  - An object makes the cluster a **classic private cluster**: `private_cluster = { private_dns_zone_id = optional(string, "System") }`.
- **When private, always:**
  - `private_cluster_enabled = true`
  - `private_cluster_public_fqdn_enabled = false`, so no public DNS name points at the private address. There's no input for it: a public name only advertises the cluster, and the module's whole point here is to stay off the internet.
  - The zone is `"System"` (AKS's own zone, in the node resource group) or the resource ID of your own `privatelink.<region>.azmk8s.io` zone, or a subzone of it. `"None"` is refused, because it needs the public name.
- **Refused at plan time:**
  - **`private_cluster` with `api_server_authorized_ip_ranges`.** The ranges would do nothing. A non-empty list together with `private_cluster` is a mistake, and the module says so.
  - **`private_cluster` without `vnet_subnet_id`.** "Your own network" means a VNet you can connect to. The AKS-managed VNet isn't one.
  - **`private_cluster` without `cluster_identity`.** The identity needs rights on the whole VNet (for the zone link), and on your zone if you bring one. The module grants roles only on subnets and won't widen that to a VNet or a DNS zone. A passed identity lets the caller grant exactly what's needed, before the cluster exists.
- **`api_server_authorized_ip_ranges` becomes optional:** still required and non-empty, with no `/0`, for a public cluster, and refused for a private one. Existing callers already pass it, so nothing changes for them.
- **Outputs:**
  - a new `private_fqdn`, the private API server's name
  - `fqdn` is described as public-only and is empty for a private cluster
- **Run command stays off.** Turning it on is still the caller's visible choice (`run_command_enabled`), with the same warning as v0.1.
- **API Server VNet Integration isn't offered in v0.2.** Revisit it when Microsoft's VM size limit is clear, or when a test shows it works on the default VM size.

## Consequences

- **No public endpoint and no public DNS name.** The API server answers only on a private address in your VNet.
- **Callers need a network path before they can use `kubectl`,** including to apply `manifests/`. The README says this first, before the inputs.
- **CI runners that run `kubectl` must sit on a connected network.** For example, Microsoft-hosted Azure DevOps agents can't reach private clusters.
- **Custom DNS servers on the VNet must resolve the private zone,** by forwarding to `168.63.129.16` or using Azure DNS Private Resolver. The interface links Microsoft's guidance.
- **Public ↔ private is a rebuild.** Changing `private_cluster` on an existing cluster replaces it. The interface says so next to the input.
- **The private endpoint lives in the node subnet. Don't modify or delete it:** the cluster stops working.
- **The integration test needs its own path in.** It's chosen before the v0.2 integration test is approved, and it isn't part of the module.

## Alternatives considered

- **API Server VNet Integration (private mode) now:** Microsoft's recommendation, and it can switch between public and private without a rebuild. It's deferred because of the documented block on v4-and-later VM sizes (the default here is a v6), the one-way switch, and the extra delegated subnet.
- **Keep the public endpoint and rely on authorized IP ranges:** that's v0.1. It's fine for a lab, but it isn't "only from my own network".
- **Allow `privateDNSZone = none` with a public name:** the name would resolve publicly to a private address. It saves a zone, but it advertises the cluster, and it's the opposite of this feature's purpose.
- **Let the module grant Network Contributor on the VNet to an identity it creates:** convenient, but it widens the module's grants from one subnet to the whole VNet. The module requires a passed identity instead.
