# Control plane logs and two security alerts. Both off unless passed: the module
# can't invent a workspace or an action group.
#
#   cluster --kube-audit-admin--> AKSAuditAdmin   \
#           --guard------------->  AKSControlPlane  > caller's workspace
#                                                    |
#                          2 log search alerts (every 15 min, look back 30)
#                                                    |
#                                  caller's action group

locals {
  # Keys become part of the alert names, and name the query files in alerts/.
  security_alerts = var.security_alerts == null ? {} : {
    pod-exec = {
      display_name = "Pod exec, attach or port-forward over SPDY in ${var.name}"
      description  = "A pod exec, attach or port-forward over SPDY, including attempts kubectl retried over SPDY. Doesn't see normal kubectl 1.31+ sessions: they use WebSockets, which kube-audit-admin doesn't record. Each session gives direct access to what the pod holds, its workload identity token included. Check Username, Namespace and Pod in the results."
      severity     = 2
    }
    rbac-change = {
      display_name = "Kubernetes RBAC changed in ${var.name}"
      description  = "A Role, ClusterRole or binding was created, changed or deleted (refused attempts included) by someone other than the cluster's own components. People get access through Azure RBAC here, so check who and why."
      severity     = 1
    }
  }
}

# kube-audit-admin -> AKSAuditAdmin: changes (create, update, patch, delete), with who
# made them. It leaves out get and list, and a WebSocket exec, attach or port-forward
# (kubectl 1.31+ default) is a get: only SPDY ones are recorded (alerts/pod-exec.kql).
# guard -> AKSControlPlane: Entra sign-ins and Azure RBAC decisions.
# kube-audit (every read too) is refused in variables.tf.
#
# Cost: kube-audit-admin arrives at about 38 MB an hour on an idle one-node cluster,
# mostly lease renewals and AKS re-patching its own add-ons. Put
# modules/workspace-audit-filter on the workspace first (about 0.6 MB an hour after).
resource "azurerm_monitor_diagnostic_setting" "cluster" {
  count = var.diagnostic_settings == null ? 0 : 1

  name                       = var.diagnostic_settings.name
  target_resource_id         = azurerm_kubernetes_cluster.this.id
  log_analytics_workspace_id = var.diagnostic_settings.log_analytics_workspace_id

  # Resource-specific tables (AKSAuditAdmin, AKSControlPlane), not AzureDiagnostics:
  # typed columns, and only these can be filtered at ingestion.
  log_analytics_destination_type = "Dedicated"

  dynamic "enabled_log" {
    for_each = toset(var.diagnostic_settings.categories)
    content {
      category = enabled_log.value
    }
  }
}

# About $0.50 a month each. Look back window_duration every evaluation_frequency
# (logs arrive 5-10 minutes late), then stay quiet for mute_duration so the overlap
# doesn't send the same alert twice. The queries are in alerts/*.kql.
resource "azurerm_monitor_scheduled_query_rules_alert_v2" "security" {
  for_each = local.security_alerts

  name                 = "${var.name}-${each.key}"
  display_name         = each.value.display_name
  description          = each.value.description
  resource_group_name  = var.resource_group_name
  location             = var.location
  scopes               = [var.diagnostic_settings.log_analytics_workspace_id]
  severity             = each.value.severity
  evaluation_frequency = var.security_alerts.evaluation_frequency
  window_duration      = var.security_alerts.window_duration

  mute_actions_after_alert_duration = var.security_alerts.mute_duration
  auto_mitigation_enabled           = false
  workspace_alerts_storage_enabled  = false

  criteria {
    query                   = file("${path.module}/alerts/${each.key}.kql")
    time_aggregation_method = "Count"
    operator                = "GreaterThan"
    threshold               = 0
  }

  action {
    action_groups = [var.security_alerts.action_group_id]
  }

  tags = var.tags

  depends_on = [azurerm_monitor_diagnostic_setting.cluster]
}
