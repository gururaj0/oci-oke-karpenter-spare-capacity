output "review_manifests" {
  value = {
    nodeclass     = local.nodeclass
    nodepools     = local.nodepools
    slot_template = local.slot_template
    buffer        = local.buffer
    example_job   = local.example_job
  }
  description = "Render-ready configuration; buffer is applied only when enable_spare_buffer=true; example_job is NEVER applied by Terraform."
}
output "spare_target" {
  value = {
    enabled                                 = var.enable_spare_buffer
    selected_unit                           = local.spare_unit
    selected_amount                         = local.spare_amount
    target_kubernetes_cpus                  = local.spare_target_cpus
    workload_slots                          = local.spare_slots
    requested_kubernetes_cpus               = local.spare_buffer_cpus
    equivalent_ocpus_before_system_overhead = local.spare_buffer_cpus / 2
    rounding_extra_kubernetes_cpus          = local.spare_buffer_cpus - local.spare_target_cpus
    requested_memory_gib                    = local.spare_buffer_memory_gib
    node_count                              = "Variable; determined by pod fit, system overhead, pod limits and available offerings"
    maximum_configured_ocpus_across_pools   = var.spot_max_ocpus + (var.enable_on_demand_fallback ? var.on_demand_max_ocpus : 0)
  }
}
