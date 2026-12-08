# Changelog

Each release lists what changed and what was proven on real Azure, failures included. Integration tests run by hand in the maintainer's own subscription ([tests/integration/](tests/integration/README.md)). Offline tests run in CI.

## v0.2.0

Two opt-in inputs. A call without them plans exactly as v0.1 did (test `v01_call_is_unchanged`).

### Added

- **`private_cluster`:** a classic private cluster, with no public endpoint or public name (`private_cluster_public_fqdn_enabled` is always false). The private DNS zone is `"System"` or your own zone; `"None"` is refused. It requires `vnet_subnet_id` and a passed `cluster_identity`. Authorized IP ranges are refused, because Azure applies them only to a public API server ([ADR 005](docs/adr/005-private-api-server.md)).
- **`pod_subnet_id`:** Azure CNI Pod Subnet with dynamic IP allocation, so pods get VNet addresses. It must be a different subnet from `vnet_subnet_id`, in the same VNet. A created identity gets the same subnet role on it ([ADR 004](docs/adr/004-flat-pod-networking.md)).
- **Output `private_fqdn`.** It's null for a public cluster.
- 20 more offline tests, 70 in all.

### Changed

- `api_server_authorized_ip_ranges` is required only for a public cluster.

### Callers must declare the pod subnet delegation

Once the cluster exists, AKS delegates the pod subnet to `Microsoft.ContainerService/managedClusters`. Microsoft's pod subnet pages don't mention this. Your subnet must declare the same `delegation` block, or every later plan tries to remove it. The block is in the [README](README.md#pod-subnet-flat-pod-networking) and [interface.md](docs/interface.md).

### Integration test 3: private API server and pod subnet (2026-12-03)

One cluster with both inputs, a passed identity holding the documented roles, and Azure Bastion as the way in.

| Attempt | Result |
| --- | --- |
| 1 | **No result.** A policy in the test subscription refused the Bastion host, so no check could reach the API server. The private cluster with the pod subnet was created. Everything was destroyed cleanly |
| 2 | **19 of 20.** The second `terraform plan` wasn't "No changes": AKS had delegated the pod subnet, and the test setup didn't declare it. Fixed by declaring the delegation in the setup and documenting it |
| 3 | **20 of 20.** The destroy finished in one run, and nothing was left behind |

Proven in attempt 3:
- the API server is private, with no public name
- `kubectl` can't reach it from outside, and works through the tunnel for a member of the admin group
- 19 pods got pod subnet addresses, and none were outside it; nodes and hostNetwork pods use the node subnet
- IMDS gives `000` from a normal pod and `200` from a hostNetwork pod (a documented Cilium limit)
- run command is refused
- the namespace baseline holds
- `private_fqdn` matches Azure
- the second plan shows "No changes"

Versions: Terraform 1.16.1, azurerm 5.15.0, Kubernetes 1.36.5.

**Not tested:**
- **azurerm 5.13 or 5.14 with v0.2's inputs.** Their fields are in azurerm 5.13.0's documentation, but v0.2 ran on 5.15.0 only.
- **A role narrower than Network Contributor for a private cluster's identity.**
- **`az aks bastion`.** The test used `az network bastion tunnel`.

## v0.1.0

The first release. A cluster with Entra-only sign-in and no local accounts, required authorized IP ranges, run command off, Cilium network policy, workload identity, and the Key Vault CSI driver. It comes with two submodules (workload identity, audit ingestion filter), two examples, and the IMDS and namespace manifests. 50 offline tests.

### Integration tests (2026-11-30 to 2026-12-03)

- **Test 1, the minimal example: passed.** Run on 2026-11-30, and again on the final v0.1 code on 2026-12-02.
  - `--admin` refused
  - run command off and refused (`BadRequest`, "disabled")
  - an admin group member allowed, a user with no role `Forbidden`
  - IMDS closed to pods
  - "No changes" on a second plan
  - destroyed in one run

  The no-role user check wasn't rerun on 2026-12-02.
- **Test 2, everything else: failed once, then passed with a fix.**
  - On 2026-12-01, `terraform destroy` needed a second run: Azure refused to delete the audit filter rule with `409 Conflict`, after its workspace was deleted.
  - v0.1.0 adds a 120-second wait on destroy only (`destroy_wait_seconds`).
  - A small test in Azure (10 workspace-and-rule pairs, no cluster) had 5 of 10 rule deletes fail without the wait, and 0 of 10 with it.
  - On 2026-12-03, the full test passed with the wait: all 16 resources were destroyed in one run, with no retry.
  - **The 409's cause is not proven.** It failed once without the fix and passed once with it.

  Everything else in test 2 passed:
  - a module-created identity on a passed subnet
  - both alerts, with their emails
  - the namespace baseline
  - SPDY exec and RBAC changes logged through the filter
  - the filter cutting audit data by about 98% (33.58 → 0.63 MB an hour)
- **On azurerm 5.13.0:** the maintainer's own cluster was rebuilt with the module, which proved v0.1's settings on that version. The integration tests ran on azurerm 5.15.0.

### Known limits

- **The exec alert sees only SPDY sessions.** `kubectl` 1.31 and later uses WebSocket for exec, which the audit log records as a `get`. Details are in [interface.md](docs/interface.md).
- **Pods on the host network still reach IMDS.** Cilium doesn't apply policy to them.
- **The IMDS rule isn't in place until you apply `manifests/`** after the cluster exists.
- **Linux nodes only.**
