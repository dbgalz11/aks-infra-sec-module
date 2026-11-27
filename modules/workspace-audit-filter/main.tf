# A WorkspaceTransforms data collection rule that filters AKSAuditAdmin before it's
# stored: about 38 MB an hour in, about 0.6 MB an hour kept, on an idle cluster.
#
# The caller attaches it. The link is the workspace's own data_collection_rule_id,
# which belongs to whoever owns the workspace, and a workspace has one workspace
# rule. If yours already has one, add the transform_kql output as another data_flow
# in it instead of using this module. Let the rule take effect (Microsoft states up
# to 30 minutes) before turning kube-audit-admin on.
#
# Same configuration as the workspace? The rule needs the workspace's ID and the
# workspace needs the rule's ID: a cycle. Build log_analytics_workspace_id from names
# ("/subscriptions/<s>/resourceGroups/<rg>/providers/Microsoft.OperationalInsights/
# workspaces/<name>") instead of referencing the workspace resource.

terraform {
  required_version = ">= 1.9"

  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = ">= 5.13, < 6.0"
    }
  }
}

locals {
  rendered = templatefile("${path.module}/transforms/aks-audit-admin.kql.tftpl", {
    platform_users = join(", ", [for u in var.platform_users : "\"${u}\""])
  })

  # Comment lines are for people reading the file; Azure gets the query alone.
  transform_kql = join("\n", [
    for line in split("\n", local.rendered) : line
    if !startswith(trimspace(line), "//") && trimspace(line) != ""
  ])
}

# Microsoft charges a processing fee only on rows dropped beyond half of what
# arrives: cents at these volumes. The daily cap counts what's left after the filter.
resource "azurerm_monitor_data_collection_rule" "this" {
  name                = var.name
  resource_group_name = var.resource_group_name
  location            = var.location
  kind                = "WorkspaceTransforms"
  description         = "Filters AKSAuditAdmin before storage: drops lease renewals and AKS housekeeping, keeps people, workloads, exec and RBAC changes."
  tags                = var.tags

  destinations {
    log_analytics {
      name                  = "workspace"
      workspace_resource_id = var.log_analytics_workspace_id
    }
  }

  data_flow {
    streams       = ["Microsoft-Table-AKSAuditAdmin"]
    destinations  = ["workspace"]
    transform_kql = local.transform_kql
  }
}
