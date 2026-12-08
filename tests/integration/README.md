# Integration tests (by hand, outside CI)

The unit tests in `tests/` prove what Terraform will ask Azure for. Only a real cluster proves Azure accepts it and that the protections hold. The maintainer runs the tests below in their own subscription before each release, never in CI ([ADR 003](../../docs/adr/003-testing-strategy.md)).

| Test | Setup | Proves | Time |
| --- | --- | --- | --- |
| [1](#test-1-the-minimal-example) | `examples/minimal/` | The defaults, as a new caller gets them | Under an hour |
| [2](#test-2-everything-else) | `tests/integration/full/` | A module-created identity on your own subnet, alerts, the audit filter, the namespace baseline | About 5 hours, mostly waiting |
| [3](#test-3-private-api-server-and-pod-subnet-v02) | `tests/integration/private-flat/` | A private API server with no public name, pods on a pod subnet, a passed identity, the manifests on both | About 1–2 hours |

**If a `.tf`, `.kql` or manifest changes after a test, rerun the tests it affects.** Record the date, the Terraform, azurerm, Kubernetes and `kubectl` versions, and each result in the release notes. Record failures too.

## Before you start

- **Tests 1 and 2 create a public IP and a virtual network,** which some subscriptions refuse by policy. In test 1 both are in the node resource group AKS creates, and in test 2 the public IP is. An exemption on your own resource group doesn't cover that group. Use a subscription where they're allowed.
- **Register the resource providers.** azurerm 5 registers none by default, and a new subscription may not have them all. The tests use `Microsoft.ContainerService`, `Microsoft.Compute`, `Microsoft.Network`, `Microsoft.ManagedIdentity`, `Microsoft.OperationalInsights` and `Microsoft.Insights`. For each one, this should print `Registered`:

  ```bash
  az provider show --namespace <provider> --query registrationState -o tsv
  ```

  If it doesn't, register it. All six took about 2 minutes in the maintainer's subscription. Running the tests with one missing hasn't been tried.

  ```bash
  az provider register --namespace <provider> --wait
  ```

- **If policy requires tags on resource groups,** set `tags`. AKS copies the cluster's tags to the node resource group.
- Start with no `.terraform.lock.hcl`, as a new caller would, so `terraform init` picks the newest azurerm in range.
- Don't reuse an existing workspace for test 2: a workspace takes only one workspace rule.

## Test 1: the minimal example

1. In `examples/minimal/`, copy `terraform.tfvars.example` to `terraform.tfvars`. Set your public IP as a /32, and a group you're in: `cluster_admin_groups = { admins = "<object id>" }`. Then run `terraform init` and `terraform apply`.
2. Run the `az aks get-credentials` command from the example's output. Then, before any workload:

   ```bash
   kubectl apply -f ../../manifests/deny-imds.yaml
   ```

3. Check:
   - [ ] `az aks get-credentials --admin` is refused: there are no local accounts.
   - [ ] Run command is off. This prints `true`:

     ```bash
     az aks show -g <resource group> -n <cluster> --query apiServerAccessProfile.disableRunCommand -o tsv
     ```

   - [ ] Run command is refused. Use an account with **both** `Microsoft.ContainerService/managedClusters/runcommand/action` and `Microsoft.ContainerService/managedClusters/commandResults/read` on the cluster (Owner and Contributor include them). **A missing-permission error doesn't count:** it doesn't show that run command is off. Neither does a timeout or a sign-in error. Microsoft doesn't appear to document the error for this, so record the one you get, without any IDs. It must say that run command is disabled:

     ```bash
     az aks command invoke -g <resource group> -n <cluster> --command "kubectl get namespaces"
     ```

   - [ ] As a member of the admin group, `kubectl get nodes` works.
   - [ ] As an Entra user with no role on the cluster, `kubectl get nodes` answers **Forbidden**. A timeout or a sign-in error doesn't count: neither reached the authorization check. Use that user's own `AZURE_CONFIG_DIR` and a copy of the kubeconfig set to sign in through the Azure CLI (`kubelogin convert-kubeconfig -l azurecli`). The file holds no credential, and this user can't download their own.
   - [ ] IMDS is closed to a normal pod and open to a hostNetwork pod. The first command prints `000` (no answer), the second `200`:

     ```bash
     kubectl run imds-pod --rm -i --restart=Never --image=curlimages/curl --command -- curl -s -m 5 -o /dev/null -w '%{http_code}\n' -H Metadata:true 'http://169.254.169.254/metadata/instance?api-version=2021-02-01'
     ```

     ```bash
     kubectl run imds-host --rm -i --restart=Never --image=curlimages/curl --overrides='{"spec":{"hostNetwork":true}}' --command -- curl -s -m 5 -o /dev/null -w '%{http_code}\n' -H Metadata:true 'http://169.254.169.254/metadata/instance?api-version=2021-02-01'
     ```

   - [ ] A second `terraform plan` shows **No changes**.
4. Run `terraform destroy`. Then check that the example's resource group and the node resource group are both gone.

## Test 2: everything else

### Build, with the filter off

1. In `tests/integration/full/`, copy `terraform.tfvars.example` to `terraform.tfvars` and fill it in. Keep `audit_filter_enabled = false`. Then run `terraform init` and `terraform apply`.
   - [ ] **The first apply creates the cluster.** The module creates the identity, grants it the subnet role, then creates the cluster. A subnet permission error here means the new role wasn't active yet. Record the error before you apply again.
   - [ ] **Both alerts are created.** The workspace is new and `AKSAuditAdmin` has no data yet, and Azure checks an alert's query when it creates the alert.
2. Get credentials and apply `deny-imds.yaml` (from this folder: `../../../manifests/deny-imds.yaml`). Check that Azure emailed the address to say it was added to the action group.
   - [ ] **The alert address is Verified in the action group.** Check this now, not when you test the alerts. Azure emails a one-time passcode, which must be entered **within 30 minutes of the action group being saved**. If it expires, open the action group in the portal and select **Resend**. An address that's already verified in the same tenant doesn't need another passcode. Where Microsoft enforces this (the rollout started as early as July 17, 2026), an unverified address gets no alerts or test notifications ([Microsoft Learn](https://learn.microsoft.com/azure/azure-monitor/alerts/action-groups#notification-types)). **Don't start the alert checks until it's Verified.**

### Measure the raw volume

3. Leave the cluster idle until **two full clock hours** have passed after it finishes building. Measure only the second: the first can still include the build. Then wait 10 minutes for late logs.
4. Run this in the workspace's Logs page, or with `az monitor log-analytics query` (`terraform output -raw workspace_customer_id` prints the ID for `-w`):

   ```kusto
   AKSAuditAdmin
   | summarize MB = round(sum(_BilledSize) / 1e6, 2), Rows = count() by bin(TimeGenerated, 1h)
   | order by TimeGenerated asc
   ```

   - [ ] Record the second full hour (documented: 33–38 MB).

### Turn the filter on

5. Set `audit_filter_enabled = true` and run `terraform apply`.
   - [ ] The plan adds the rule and changes only the workspace's link to it. The cluster doesn't change.
   - [ ] **Azure accepts the rule.** A rejected query fails here with `InvalidPayload`; no mock can show that.
6. Wait at least 30 minutes, then leave the cluster idle for one full clock hour, plus 10 minutes for late logs. Run the same query again.
   - [ ] Record that hour (documented: about 0.6 MB). If it's far off, correct the documentation. Don't repeat the test until it matches.

### Check the alerts, with the filter on

7. Create a pod to connect to, and wait until it's ready:

   ```bash
   kubectl run target --image=curlimages/curl --command -- sleep 3600
   ```

   ```bash
   kubectl wait --for=condition=Ready pod/target --timeout=120s
   ```

8. Run one exec over each protocol, **the WebSocket one first** (the default in `kubectl` 1.31+):

   ```bash
   kubectl exec target -- cat /etc/resolv.conf
   ```

   ```bash
   KUBECTL_REMOTE_COMMAND_WEBSOCKETS=false kubectl exec target -- cat /etc/hostname
   ```

   Run this query until the SPDY exec shows up. Then wait another 10 minutes and run it once more, so slow logs can't explain a missing WebSocket exec. `RequestUri` shows which command each row ran:

   ```kusto
   AKSAuditAdmin
   | where tostring(ObjectRef.resource) == "pods" and tostring(ObjectRef.subresource) == "exec"
   | project RequestReceivedTime, AuditId, Verb, Stage, Username = tostring(User.username), RequestUri
   | order by RequestReceivedTime asc
   ```

   - [ ] The SPDY exec is there, as verb `create`. It can have one row per audit stage, all with the same `AuditId`.
   - [ ] The WebSocket exec isn't. This is the alert's [documented limit](../../docs/interface.md#exec-attach-and-port-forward). **If it does appear, the limit no longer holds for these versions: update the documentation.**
   - [ ] The pod-exec alert email arrives (allow 30 minutes).
9. Change an RBAC object:

   ```bash
   kubectl create role alert-test --verb=get --resource=pods
   ```

   - [ ] The rbac-change alert email arrives (allow 30 minutes). Then run `kubectl delete role alert-test`.

### Check the namespace baseline

Run the probes **before and after** applying the baseline. A connection that never worked proves nothing when it fails.

10. Create the namespace with a web server in it, and save the server's IP:

    ```bash
    kubectl create namespace baseline-test
    ```

    ```bash
    kubectl run web -n baseline-test --image=nginx:stable --port=80
    ```

    ```bash
    kubectl wait -n baseline-test --for=condition=Ready pod/web --timeout=120s
    ```

    ```bash
    WEB_IP=$(kubectl get pod web -n baseline-test -o jsonpath='{.status.podIP}')
    ```

11. Run these three probes. Before the baseline, each prints an HTTP status code, not `000`.

    Ingress, from the `default` namespace:

    ```bash
    kubectl run probe-in -n default --rm -i --restart=Never --image=curlimages/curl --command -- curl -s -m 5 -o /dev/null -w '%{http_code}\n' "http://$WEB_IP"
    ```

    Outbound HTTPS, which also needs DNS:

    ```bash
    kubectl run probe-https -n baseline-test --rm -i --restart=Never --image=curlimages/curl --command -- curl -s -m 5 -o /dev/null -w '%{http_code}\n' https://mcr.microsoft.com/
    ```

    Outbound HTTP, port 80:

    ```bash
    kubectl run probe-http -n baseline-test --rm -i --restart=Never --image=curlimages/curl --command -- curl -s -m 5 -o /dev/null -w '%{http_code}\n' http://mcr.microsoft.com/
    ```

12. Apply the baseline **to that namespace only**. Never apply `manifests/` with `-R`: the baseline names no namespace, so it would deny ingress in whichever one is current.

    ```bash
    kubectl apply -n baseline-test -f ../../../manifests/namespace-baseline/
    ```

    Run the three probes again:

    - [ ] Ingress prints `000`.
    - [ ] Outbound HTTPS still prints a status code, so DNS and port 443 work.
    - [ ] Outbound HTTP prints `000`.

### Finish

13. Run `terraform plan`.
    - [ ] It shows **No changes**.
14. Run `terraform destroy`. It pauses for about 2 minutes after the workspace is deleted: that's the filter's destroy wait (`destroy_wait_seconds`).
    - [ ] It finishes in one run, with no `409`, and the test's resource group and the node resource group are both gone.

## Test 3: private API server and pod subnet (v0.2)

**Run on 2026-12-03; passed on the third attempt.** Attempt 1 was stopped by a policy in the test subscription before any check ran. Attempt 2 passed 19 of 20: the second `terraform plan` wanted to remove the delegation AKS adds to the pod subnet. The fix declares that delegation in this setup. Attempt 3 passed 20 of 20, and the destroy finished in one run (azurerm 5.15.0, Kubernetes 1.36.5).

**Not tested yet:** whether a role narrower than Network Contributor on the VNet is enough for a private cluster's identity. Pass one in `identity_vnet_role` to find out.

**You need a way in.** A private API server answers only inside its VNet, and the module keeps run command off. This setup can create Azure Bastion (Standard, native client tunneling) with `bastion_enabled = true`. It costs by the hour while it exists. A VPN or peering you already have into the test VNet works too: then leave Bastion off. `terraform apply` and `terraform destroy` don't need the way in. Only `kubectl` does.

### Build

1. In `tests/integration/private-flat/`, copy `terraform.tfvars.example` to `terraform.tfvars`. Set a group you're in, and `bastion_enabled = true` unless you have your own way in. There are no authorized ranges: the module refuses them for a private cluster. The pod subnet in `main.tf` declares the delegation AKS adds (see `pod_subnet_id` in [interface.md](../../docs/interface.md)); without it, every plan after the first tries to remove it.
2. Run `terraform init` and `terraform apply`.
   - [ ] The cluster creates with the passed identity. If AKS refuses for missing rights on a subnet, the VNet or the DNS zone link, that's a finding: record the error without IDs.

### Check the API server is private

3. These read Azure Resource Manager, so they work from anywhere:

   ```bash
   az aks show -g <resource group> -n <cluster> --query "{private:apiServerAccessProfile.enablePrivateCluster, publicName:apiServerAccessProfile.enablePrivateClusterPublicFqdn, fqdn:fqdn, privateFqdn:privateFqdn, zone:apiServerAccessProfile.privateDnsZone}" -o json
   ```

   - [ ] `private` is `true`, `publicName` is `false`, and `fqdn` is empty or null.
   - [ ] `privateFqdn` is set, and `zone` is `system`.
   - [ ] `terraform output private_fqdn` matches `privateFqdn`.
4. Run the `az aks get-credentials` command from the output. Then, **without** the way in:
   - [ ] `kubectl get nodes` fails: the name doesn't resolve, or the connection times out. That's the point. Record which.
5. Open the way in. With Bastion, test 3 used `az network bastion tunnel` (the Bastion ID from `terraform output bastion_id`) to a local port, with a copy of the kubeconfig pointed at that port and TLS still checked against the private name. Microsoft also documents `az aks bastion` (Microsoft Learn, "Connect to AKS private cluster by using Azure Bastion"), but its example uses `--admin`, which this module refuses; it hasn't been tried with an Entra kubeconfig.
   - [ ] Through it, as a member of the admin group, `kubectl get nodes` works.

### Check everything else, through the way in

6. Apply the IMDS rule before any workload:

   ```bash
   kubectl apply -f ../../../manifests/deny-imds.yaml
   ```

7. Check:
   - [ ] **Pods use the pod subnet.** In `kubectl get pods -A -o wide`, every pod that isn't `hostNetwork` has an address in `10.40.1.0/24`. hostNetwork pods show node addresses, in `10.40.0.0/24`.
   - [ ] IMDS: `000` from a normal pod, `200` from a hostNetwork pod. Use the same two commands as test 1.
   - [ ] Run command is off, and refused with the error test 1 recorded.
   - [ ] The namespace baseline blocks incoming traffic and outbound HTTP, and allows outbound HTTPS. Use the same probes as [test 2](#check-the-namespace-baseline), before and after applying it.

### Finish

8. Close the way in. Run `terraform plan`.
   - [ ] It shows **No changes**.
9. Run `terraform destroy`.
   - [ ] It finishes in one run. The test's resource group (with the Bastion, if you made one) and the node resource group are both gone.

