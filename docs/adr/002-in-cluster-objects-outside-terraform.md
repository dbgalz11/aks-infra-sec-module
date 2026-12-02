# 002. In-cluster objects ship as `manifests/`, not through the kubernetes provider

- Status: Accepted
- Date: 2026-11-27

## Context

Two protections live inside the cluster, as Kubernetes objects, not as Azure settings:

- **The IMDS deny rule.** The node's metadata endpoint (`169.254.169.254`) gives a token for every managed identity attached to the node (the kubelet identity, the Key Vault add-on identity) to any process that can reach it, with no credential. A pod's traffic leaves through the node, so IMDS can't tell a pod from the kubelet. Measured on a real cluster: pods in any namespace got a kubelet token, valid 24 hours. Once the kubelet identity holds `AcrPull` or anything else, every pod inherits it. Workloads here use workload identity, which never touches IMDS, so pods have no reason to reach it.
- **Per-namespace network policy:** deny ingress, allow DNS to CoreDNS and HTTPS out, except IMDS.

The obvious way to create them is the `kubernetes` (or `helm`) provider, in the same root and the same apply as the cluster. That doesn't work reliably:

- **A provider can't be configured from a resource that doesn't exist yet.** Its `host` and credentials come from the cluster's attributes, which are unknown on the first plan. Terraform's own documentation warns against configuring a provider from a resource managed in the same configuration: it may plan with an unconfigured provider, fail, or work by accident.
- **Credentials are harder than usual here, by design.** Local accounts are off, so there's no client certificate. The provider would need kubelogin's exec plugin and an Entra identity with an Azure RBAC data role, granted (and propagated) before the provider connects.
- **The API server accepts direct connections only from authorized ranges.** These providers connect directly, so whatever runs `apply` must be inside them, which ties a module's apply to the caller's network.
- **A module containing provider configuration** can't be used with `count`, `for_each` or `depends_on`, and providers inside modules are discouraged by Terraform.
- **The Cilium rule needs Cilium's CRDs,** which exist only once the data plane is running on nodes.

## Decision

- **The module creates only Azure resources.** In-cluster objects ship as plain YAML in `manifests/`:
  - `manifests/deny-imds.yaml`: a `CiliumClusterwideNetworkPolicy` with `egressDeny` to `169.254.169.254/32` for every pod outside `kube-system`, and `enableDefaultDeny` off, so it removes that one address and nothing else. Cluster-wide, so a new namespace is covered from its first pod. `kube-system` is left out because AKS's own pods need IMDS. hostNetwork pods aren't Cilium endpoints, so the node itself keeps IMDS.
  - `manifests/namespace-baseline/`: a template `NetworkPolicy` pair to copy per namespace (deny ingress; egress DNS and TCP 443, IMDS excepted). A second layer that keeps a namespace closed if the cluster-wide rule is ever removed.
- **The caller applies them after the cluster exists,** with `kubectl` or any GitOps tool: `kubectl apply -f manifests/deny-imds.yaml` once, then `kubectl apply -n <namespace> -f manifests/namespace-baseline/` for each workload namespace. Never `manifests/` with `-R`: the baseline names no namespace, so it would land in whichever one is current. The README and the examples show the command, and the root module's description says it.
- **Integration tests prove them** ([ADR 003](003-testing-strategy.md)): IMDS times out from a normal pod and still answers a hostNetwork pod.

## Consequences

- **A window without the rule.** From creation until `manifests/` is applied, pods can reach IMDS. A fresh cluster runs only AKS's own pods, so the window matters only if workloads are deployed first. The README puts the apply step before any workload.
- **Two steps instead of one.** The trade is a Terraform apply that never needs to reach the API server.
- **Engine-agnostic delivery.** Plain YAML works with `kubectl`, Flux, Argo CD or the AKS GitOps extension, and can be reviewed and scanned (checkov) like any manifest.
- **Drift isn't Terraform's to see.** Someone can delete the rule and `terraform plan` stays clean. GitOps reconciliation, or the integration probe, is how a caller would notice.

## Alternatives considered

- **`kubernetes`/`helm` provider in the same apply:** the problems above. Works in a separate root (a second state that reads the first one's outputs), which callers are free to do with these same manifests. The module doesn't force that layout on them.
- **The `kubectl` community provider:** same provider-configuration problem, plus a third-party dependency in a security module.
- **AKS Run Command (`az aks command invoke`) from a `local-exec` or `azapi` action:** runs as the caller's Entra identity without network reach, but hides cluster objects inside a provisioner, with no drift detection and a hard dependency on the CLI.
- **The AKS GitOps (Flux) extension through `azapi`:** a sound way to deliver `manifests/` from Azure itself, worth revisiting. Out of v0.1: it adds a provider, a Git source and an extension to a module whose job is the cluster.
- **AKS "IMDS restriction" (preview):** AKS blocks IMDS for non-hostNetwork pods with node rules. A preview with no SLA, no azurerm argument, and incompatible with the Azure Policy add-on. Revisit at GA.
