# 003. Testing: mock-provider unit tests in public CI, integration tests outside it

- Status: Accepted
- Date: 2026-11-27

## Context

A security module's claims ("local accounts are off", "an empty IP list is refused") need tests that run on every pull request. The repo is public, so anyone can fork it and open a pull request.

- **A workflow that holds cloud access runs whatever code the pull request brings.** A `terraform test` or `plan` executes the fork's configuration and the providers it names; a test, a provider or an `external` data source can read environment variables and tokens and send them anywhere. GitHub withholds secrets and OIDC tokens from fork pull requests by default, but `pull_request_target`, `workflow_run` chains, or a maintainer approving a run with secrets all reopen the door. The only rule with no exceptions is that there's nothing to steal.
- **Real integration tests need real Azure:** a cluster takes minutes to build, costs money, and needs credentials.
- **Terraform can test without a cloud:** `terraform test` (Terraform 1.6) with `mock_provider` (1.7) replaces a provider with one that returns generated values, so a plan runs offline. Mocked values are generated at apply by default; `override_during = plan` (1.11) makes them known at plan time.

## Decision

- **Unit tests, in public CI, on every pull request:** `tests/*.tftest.hcl` with `mock_provider "azurerm"` and `command = plan`. They check:
  - **The always-on settings** (`local_account_disabled`, Azure RBAC, OIDC, workload identity, Cilium data plane and policy, no admin groups, `temporary_name_for_rotation`) are set in the plan, whatever the inputs;
  - **Every refusal** with `expect_failures`: empty or `/0` authorized ranges, `kube-audit` in categories, `userDefinedRouting` without a subnet, alerts without `kube-audit-admin`, bad names, a DNS IP outside the service range; from v0.2, ranges on a private cluster, a private cluster without a subnet or an identity, the `None` zone or a zone that isn't an AKS private zone, and a pod subnet that's missing its node subnet, is the node subnet, or is in another VNet;
  - **Each switch and optional tier:** Key Vault CSI off; run command off by default or when null, and on only when asked; diagnostics and alerts created only when passed; the cluster identity and its subnet grant created only when none is passed; admin role assignments, one per group; from v0.2, a call without the new inputs plans exactly as v0.1 did, a pod subnet switches off overlay and gets a created identity's role, and a private cluster sends no ranges and never a public name;
  - **Outputs:** no kubeconfig output exists; the issuer output is sensitive;
  - **Every example and the integration setup plans,** with sample inputs. `terraform validate` isn't enough: input values are unknown then, so it can't see a sensitive `for_each` key or a `count` that isn't known at plan time;
  - **Submodules:** one federated credential per service account with the exact subject; the filter query contains none of the forms transformations reject (`iff`, `not(`, `dynamic(`).
- **CI holds no Azure credentials, anywhere.** No `id-token: write`, no secrets, no `pull_request_target`. Workflow `permissions: {}`, `contents: read` per job. Fake IDs in tests are all-zero GUIDs and `example` names.
- **CI jobs:** `terraform fmt -check`; `terraform validate` on the **floor version** (1.9.x) and on the current pinned version, for the root, both submodules and both examples; `terraform test` on the current version (mocks need 1.7, `override_during` 1.11, so tests run newer than the floor); tflint; checkov on Terraform and `manifests/`; gitleaks. Actions pinned to full SHAs.
- **Integration tests, outside CI, run by the maintainer** in their own subscription: three setups with the real provider, steps in [`tests/integration/`](../../tests/integration/README.md). The first, `examples/minimal/`, covers the defaults. The second, `tests/integration/full/`, covers what that example doesn't: a module-created identity on a passed subnet, alerts that email, the audit filter applied for real with its volume measured before and after, and the namespace baseline. The third, `tests/integration/private-flat/` (v0.2), covers a private API server and a pod subnet on one cluster, with a passed identity and an optional Azure Bastion as the test's way in. Between them they check:
  - `az aks get-credentials --admin` is refused;
  - run command is refused, for someone who holds both Azure actions it needs;
  - an Entra user without a role is refused, and with one is allowed;
  - IMDS times out from a normal pod and answers a hostNetwork pod;
  - with diagnostics on, an exec over SPDY lands in `AKSAuditAdmin` as verb `create`, and a normal (WebSocket) one doesn't: the alert's documented limit;
  - with `private_cluster`: no public name, `kubectl` fails without the way in and works through it;
  - with `pod_subnet_id`: pods get pod subnet addresses, and the manifests still hold;
  - a second `terraform plan` shows **No changes**.

  Then destroys everything. Results go in the release notes, with the date and versions.

## Consequences

- **Fork pull requests are safe to run:** CI has no credentials, so a malicious test can waste minutes, not reach a cloud.
- **Mocks prove what Terraform will ask for, not what Azure will accept.** A valid plan can still be refused by Azure (an unsupported combination, an API-side rule, a KQL form the service rejects). Only the integration run catches those, so a release without one isn't a release.
- **Mocks still need provider schemas:** `terraform init` downloads azurerm from the registry. Network access, but no credentials.
- **Two Terraform versions in CI** keep the `>= 1.9` claim honest.
- **Integration costs are the maintainer's:** three small clusters per release, one for under an hour, one for about five (most of it waiting to measure log volume) and, from v0.2, one for an hour or two plus Bastion while it exists.

## Alternatives considered

- **Integration tests in CI with OIDC to a sandbox subscription:** the standard for private repos. In a public one it needs every fork-PR path closed forever, and a single mistake hands a cloud identity to a stranger. Possible later as a manually triggered, environment-protected job on `main` only; not in v0.1.
- **Terratest (Go):** powerful for integration tests, but a second language and toolchain; `terraform test` covers unit tests natively.
- **Plan against a real subscription with a read-only identity:** still a credential in public CI, and plan output carries subscription and tenant IDs.
- **No unit tests, integration only:** slow, costly feedback, and no check at all on contributors' pull requests.
