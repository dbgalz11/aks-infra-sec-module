# modules/workspace-audit-filter, run through the root's test command. A plan can't
# prove Azure accepts the query; it can prove the query avoids the forms Azure is
# known to reject, which otherwise fail with nothing but InvalidPayload.

mock_provider "azurerm" {
  override_during = plan

  # A fixed ID, known at plan, so the destroy wait's link to the rule can be checked.
  mock_resource "azurerm_monitor_data_collection_rule" {
    defaults = {
      id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-logs/providers/Microsoft.Insights/dataCollectionRules/dcr-example-transforms"
    }
  }
}

variables {
  name                       = "dcr-example-transforms"
  resource_group_name        = "rg-logs"
  location                   = "eastus2"
  log_analytics_workspace_id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-logs/providers/Microsoft.OperationalInsights/workspaces/log-example"
}

run "filters_aks_audit_admin" {
  command = plan

  module {
    source = "./modules/workspace-audit-filter"
  }

  assert {
    condition = (
      azurerm_monitor_data_collection_rule.this.kind == "WorkspaceTransforms" &&
      azurerm_monitor_data_collection_rule.this.data_flow[0].streams == tolist(["Microsoft-Table-AKSAuditAdmin"])
    )
    error_message = "The rule must be a workspace transformation for AKSAuditAdmin."
  }

  assert {
    condition     = azurerm_monitor_data_collection_rule.this.data_flow[0].transform_kql == output.transform_kql
    error_message = "The output must be the exact query the rule sends."
  }

  assert {
    condition     = startswith(output.transform_kql, "source")
    error_message = "Comment lines must be stripped: the query starts at source."
  }

  assert {
    condition = (
      !can(regex("\\biff\\s*\\(", output.transform_kql)) &&
      !can(regex("\\bnot\\s*\\(", output.transform_kql)) &&
      !can(regex("\\bdynamic\\s*\\(", output.transform_kql))
    )
    error_message = "The query uses a form transformations reject: iff(), not() or dynamic()."
  }

  assert {
    condition     = strcontains(output.transform_kql, "fUser in (\"aksService\", \"masterclient\")")
    error_message = "The default platform users must be written into the query."
  }

  # The destroy wait (see main.tf). Its order can't be checked in a plan; the offline
  # graph check and the integration run do that.
  assert {
    condition     = time_sleep.destroy_wait.destroy_duration == "120s" && time_sleep.destroy_wait.create_duration == null
    error_message = "The rule needs a 120 s wait on destroy, and none on create."
  }

  assert {
    condition     = time_sleep.destroy_wait.triggers["data_collection_rule_id"] == azurerm_monitor_data_collection_rule.this.id
    error_message = "The wait must depend on the rule."
  }

  assert {
    condition     = output.data_collection_rule_id == azurerm_monitor_data_collection_rule.this.id
    error_message = "The output must be the rule's ID."
  }
}

run "custom_destroy_wait" {
  command = plan
  module {
    source = "./modules/workspace-audit-filter"
  }
  variables {
    destroy_wait_seconds = 300
  }
  assert {
    condition     = time_sleep.destroy_wait.destroy_duration == "300s"
    error_message = "destroy_wait_seconds must set the wait."
  }
}

run "destroy_wait_can_be_turned_off" {
  command = plan
  module {
    source = "./modules/workspace-audit-filter"
  }
  variables {
    destroy_wait_seconds = 0
  }
  assert {
    condition     = time_sleep.destroy_wait.destroy_duration == "0s"
    error_message = "0 must turn the wait off."
  }
}

run "refuses_a_fractional_destroy_wait" {
  command = plan
  module {
    source = "./modules/workspace-audit-filter"
  }
  variables {
    destroy_wait_seconds = 1.5
  }
  expect_failures = [var.destroy_wait_seconds]
}

run "refuses_a_destroy_wait_over_30_minutes" {
  command = plan
  module {
    source = "./modules/workspace-audit-filter"
  }
  variables {
    destroy_wait_seconds = 1801
  }
  expect_failures = [var.destroy_wait_seconds]
}

run "refuses_a_negative_destroy_wait" {
  command = plan
  module {
    source = "./modules/workspace-audit-filter"
  }
  variables {
    destroy_wait_seconds = -1
  }
  expect_failures = [var.destroy_wait_seconds]
}

run "custom_platform_users" {
  command = plan

  module {
    source = "./modules/workspace-audit-filter"
  }

  variables {
    platform_users = ["aksService", "masterclient", "extra-client"]
  }

  assert {
    condition     = strcontains(output.transform_kql, "fUser in (\"aksService\", \"masterclient\", \"extra-client\")")
    error_message = "Passed platform users must be written into the query."
  }
}

run "refuses_a_quote_in_a_platform_user" {
  command = plan
  module {
    source = "./modules/workspace-audit-filter"
  }
  variables {
    platform_users = ["x\") or true or (\"y"]
  }
  expect_failures = [var.platform_users]
}

run "refuses_a_bad_workspace_id" {
  command = plan
  module {
    source = "./modules/workspace-audit-filter"
  }
  variables {
    log_analytics_workspace_id = "log-example"
  }
  expect_failures = [var.log_analytics_workspace_id]
}
