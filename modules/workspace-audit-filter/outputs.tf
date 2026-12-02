output "data_collection_rule_id" {
  description = "Set this as the workspace's data_collection_rule_id to turn the filter on. It's the rule's ID, read through the destroy wait: use this output, not the ID from elsewhere, or the wait doesn't apply."
  value       = time_sleep.destroy_wait.triggers["data_collection_rule_id"]
}

output "transform_kql" {
  description = "The query alone, for a workspace that already has a workspace rule: add it there as a data_flow for Microsoft-Table-AKSAuditAdmin."
  value       = local.transform_kql
}
