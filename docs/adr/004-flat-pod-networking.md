# 004. Flat pod networking as an optional pod subnet; overlay stays the default

- Status: Accepted (v0.2)
- Date: 2026-12-03

## Context

v0.1 fixes the cluster to **Azure CNI Overlay**: pods get addresses from `pod_cidr`, a private range that exists only inside the cluster. When a pod talks to anything outside it, the node translates the source address to its own (SNAT). That's why overlay works in any VNet without planning pod addresses, and why Microsoft recommends it as the default.

The cost of overlay is visibility. A firewall, an NSG or a flow log outside the cluster sees **the node**, never the pod. In a network where a firewall decides who may reach what, every pod on a node looks the same.

**Azure CNI Pod Subnet** gives pods real VNet addresses from a second subnet ([Microsoft Learn, "Azure CNI Pod Subnet"](https://learn.microsoft.com/azure/aks/concepts-network-azure-cni-pod-subnet)). Two modes exist:

- **Dynamic IP allocation:** addresses handed out per pod from the pod subnet. Pod subnets up to `/16`; default 110 pods per node, the same value v0.1 already sets.
- **Static block allocation:** `/28` blocks per node, for very large clusters (up to about a million pods).

Facts that shape the design:

- Cilium supports both overlay and pod subnet, so the data plane and policy engine stay the same ([Microsoft Learn, "Plan pod networking"](https://learn.microsoft.com/azure/aks/plan-pod-networking)).
- The pod subnet must be in the same VNet as the node subnet, so a bring-your-own node subnet is required.
- Microsoft documents **Network Contributor on both the node and pod subnets** for the cluster identity, and the node subnet can't be delegated ([Microsoft Learn, "Configure Azure CNI Pod Subnet: dynamic IP allocation"](https://learn.microsoft.com/azure/aks/configure-azure-cni-dynamic-ip-allocation)).
- Every pod uses a VNet address, so the address space has to be planned.
- **AKS delegates the pod subnet to itself** once the cluster exists: a delegation named `aks-delegation` to `Microsoft.ContainerService/managedClusters`, with the action `Microsoft.Network/virtualNetworks/subnets/join/action`. Seen in integration test 3 on 2026-12-03, where the second plan tried to remove it. The Microsoft Learn pages above don't describe it; the troubleshooting page for `SubnetIsDelegated` only says not to delegate the node subnet.
- azurerm 5.15.0 has `default_node_pool.pod_subnet_id`. Checked offline against the provider's schema, 2026-12-03.

## Decision

- **One new optional input, `pod_subnet_id`, default `null`.**
  - `null` keeps v0.1's overlay exactly. No current caller's plan changes.
  - Set, the cluster uses Azure CNI Pod Subnet with **dynamic IP allocation**: `network_plugin = "azure"` with no `network_plugin_mode`, and `pod_subnet_id` on the system pool. `network.pod_cidr` isn't sent.
- **Refused at plan time:**
  - `pod_subnet_id` without `vnet_subnet_id`
  - `pod_subnet_id` equal to `vnet_subnet_id`
  - a pod subnet in a different VNet from the node subnet (checked by comparing the IDs up to `/subnets/`, when both are known at plan time)
- **The cluster identity's rights:**
  - **Passed identity (recommended):** the module grants nothing. The caller grants the documented rights on both subnets.
  - **Created identity:** the module grants `cluster_identity_subnet_role` on the pod subnet too, the same pattern it already uses for the node subnet. The pod subnet ID must then be known at plan time, as the node subnet's already must.
- **Create-time only.** Switching an existing cluster between overlay and pod subnet isn't something the module supports in place. The interface says so next to the input.
- **Static block allocation is out of scope.** It's for clusters far larger than a single system pool, and it can't share a subnet with dynamic mode.

## Consequences

- **Firewalls, NSGs and flow logs can see which pod made a connection** inside the VNet and across peerings. Traffic to the internet through the load balancer is still translated.
- **Address planning becomes the caller's job.** Pods and nodes no longer share a private range, so a pod subnet that's too small stops pods from starting. The interface gives the sizing rule.
- **The manifests must still hold.** `deny-imds.yaml` and the namespace baseline are Cilium and Kubernetes policies, which don't depend on the addressing mode. Integration test 3 confirmed it with a pod subnet (2026-12-03): IMDS `000` from a normal pod, `200` from a hostNetwork pod, and the namespace baseline held.
- **The caller's pod subnet must declare the delegation AKS adds.** The subnet belongs to the caller, so the module can't declare it. Without it, every plan after the first shows a change that would remove the delegation. The interface says so next to `pod_subnet_id`, and the integration setup shows the block.
- **Created identities get one more role assignment,** on the pod subnet. That's a second grant to review on the IAM page, and one more reason to pass your own identity.

## Alternatives considered

- **Keep overlay only:** simplest, but it leaves out the one thing flat networking gives: firewalls and NSGs that can tell pods apart.
- **Azure CNI Node Subnet (pods and nodes in one subnet):** Microsoft calls it legacy. It reserves addresses per node up front and runs out of addresses easily.
- **A `network_mode` switch (`overlay` / `flat`) plus the subnet:** two inputs that can disagree. The subnet alone says everything.
