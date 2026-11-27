output "data_collection_rule_id" {
  description = "Set this as the workspace's data_collection_rule_id to turn the filter on."
  value       = azurerm_monitor_data_collection_rule.this.id
}

output "transform_kql" {
  description = "The query alone, for a workspace that already has a workspace rule: add it there as a data_flow for Microsoft-Table-AKSAuditAdmin."
  value       = local.transform_kql
}
