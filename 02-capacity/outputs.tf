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
    enabled                                      = var.enable_spare_buffer
    unit                                         = "OCPUs"
    target_ocpus                                 = var.spare_ocpus
    slot_ocpus                                   = var.slot_ocpus
    workload_slots                               = local.spare_slots
    effective_spare_ocpus_before_system_overhead = local.spare_buffer_ocpus
    rounding_extra_ocpus                         = local.spare_buffer_ocpus - var.spare_ocpus
    requested_memory_gib                         = local.spare_buffer_memory_gib
    node_count                                   = "Variable; determined by pod fit, system overhead, pod limits and available offerings"
    maximum_configured_ocpus_across_pools        = var.spot_max_ocpus + (var.enable_on_demand_fallback ? var.on_demand_max_ocpus : 0)
  }
}
