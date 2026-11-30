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
    workload_slots                          = var.spare_workload_slots
    requested_kubernetes_cpus               = var.spare_workload_slots * var.slot_cpu_vcpus
    equivalent_ocpus_before_system_overhead = var.spare_workload_slots * var.slot_cpu_vcpus / 2
    requested_memory_gib                    = var.spare_workload_slots * var.slot_memory_gib
    node_count                              = "Variable; determined by pod fit, system overhead, pod limits and available offerings"
    maximum_configured_ocpus_across_pools   = var.spot_max_ocpus + (var.enable_on_demand_fallback ? var.on_demand_max_ocpus : 0)
  }
}
