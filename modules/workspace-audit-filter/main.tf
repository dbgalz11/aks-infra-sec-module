# A WorkspaceTransforms data collection rule that filters AKSAuditAdmin before it's
# stored: 33-38 MB an hour in, about 0.6 MB an hour kept, on idle one-node clusters.
#
# The caller attaches it. The link is the workspace's own data_collection_rule_id,
# which belongs to whoever owns the workspace, and a workspace has one workspace
# rule. If yours already has one, add the transform_kql output as another data_flow
# in it instead of using this module. Let the rule take effect (Microsoft states up
# to 30 minutes) before turning kube-audit-admin on.
#
# Same configuration as the workspace? Use two applies, like tests/integration/full:
# create the workspace first, then add this module and link the workspace to the rule.
# Creating both in the first apply is untested. Terraform may create the rule before
# the workspace it points at.
#
# The rule needs the workspace's ID and the workspace needs the rule's ID: a cycle.
# Build log_analytics_workspace_id from names ("/subscriptions/<s>/resourceGroups/<rg>/
# providers/Microsoft.OperationalInsights/workspaces/<name>") instead of referencing
# the workspace resource. That only avoids the cycle. It doesn't make Terraform create
# the workspace first.
#
# Link the workspace through the data_collection_rule_id output, never the rule's ID
# from anywhere else: the output carries the destroy wait (time_sleep below).

terraform {
  required_version = ">= 1.9"

  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = ">= 5.13, < 6.0"
    }
    time = {
      source  = "hashicorp/time"
      version = ">= 0.14, < 1.0"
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

  # With the wait's: a rule that's removed or replaced is deleted only after the
  # workspace has moved off it. See the wait below.
  lifecycle {
    create_before_destroy = true
  }
}

# The destroy wait. Without it, Azure refused the rule's DELETE in 5 of 10 test
# destroys with "Data collection rule has been modified before operation completed"
# (409), straight after the workspace delete finished. Azure seems to update the rule
# in the background once its workspace or link is gone. A retry a minute later always
# worked. The cause isn't proven, so the wait is set from the retries.
#
# The data_collection_rule_id output reads this resource, so a workspace linked
# through it depends on the wait, and the wait depends on the rule. Terraform destroys
# in reverse: the workspace, then this wait, then the rule.
#
# create_before_destroy (here and on the rule) sets the order when the workspace stays:
#   - filter removed: Terraform unlinks the workspace, waits, then deletes the rule.
#     Without it, Terraform deletes the rule first, while the workspace still links to it.
#   - rule replaced (a new name): the new rule is created, the workspace is relinked,
#     then the wait, then the old rule is deleted.
# Checked offline with a local stand-in; only full destroys are tested in Azure.
# Creating isn't slowed down.
resource "time_sleep" "destroy_wait" {
  destroy_duration = "${var.destroy_wait_seconds}s"

  triggers = {
    data_collection_rule_id = azurerm_monitor_data_collection_rule.this.id
  }

  lifecycle {
    create_before_destroy = true
  }
}
