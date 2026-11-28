# Integration test (by hand, outside CI)

The unit tests in `tests/` prove what Terraform will ask Azure for. Only a real cluster proves Azure accepts it and that the protections hold. This runs in the maintainer's own subscription before each release, never in CI ([ADR 003](../../docs/adr/003-testing-strategy.md)). Expect one cluster for well under an hour.

## Steps

1. In `examples/minimal/`, fill `terraform.tfvars` from the example file, with your public IP as a /32 and a group you're in as `cluster_admin_groups = { admins = "<object id>" }`. Then `terraform init` and `terraform apply`.
2. `az aks get-credentials` as the example's output shows, then `kubectl apply -f ../../manifests/`.
3. Check, read-only:
   - [ ] `az aks get-credentials --admin` is refused: there are no local accounts.
   - [ ] `kubectl get nodes` works as a member of the admin group, and is refused for an Entra user with no role on the cluster.
   - [ ] From a normal pod in a new namespace, `169.254.169.254` times out.
   - [ ] From a hostNetwork pod, IMDS still answers: the node keeps it.
   - [ ] With diagnostics on, a `kubectl exec` shows in `AKSAuditAdmin` as verb `create` (allow 5-10 minutes).
   - [ ] A second `terraform plan` shows **No changes**.
4. `terraform destroy`.

Record the date, Terraform and azurerm versions, and each result in the release notes.
