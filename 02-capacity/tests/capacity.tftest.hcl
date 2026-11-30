# No real cluster or OCI resources: the Kubernetes provider is mocked.
mock_provider "kubernetes" {}
variables {
  kubeconfig_path    = "tests/kubeconfig.yaml"
  kubeconfig_context = "mocked"
  platform = {
    cluster_ocid                    = "ocid1.cluster.oc1.iad.fixture"
    compartment_ocid                = "ocid1.compartment.oc1..fixture"
    region                          = "us-ashburn-1"
    node_subnet_ocid                = "ocid1.subnet.oc1.iad.nodefixture"
    pod_subnet_ocid                 = "ocid1.subnet.oc1.iad.podfixture"
    oke_image_ocid                  = "ocid1.image.oc1.iad.fixture"
    availability_zones              = ["US-ASHBURN-AD-1"]
    name_prefix                     = "customer-batch"
    capacity_buffer_feature_enabled = true
  }
}
run "buffer_disabled_by_default" {
  command = plan
  assert {
    condition     = length(kubernetes_manifest.buffer) == 0 && output.spare_target.workload_slots == 30
    error_message = "Default must create no buffer and preserve the requested 30-slot target."
  }
  assert {
    condition     = output.review_manifests.nodepools.spot.spec.limits.cpu == "640" && output.review_manifests.nodepools["on-demand"].spec.limits.cpu == "128"
    error_message = "Convert OCI OCPUs to Kubernetes CPUs; track each pool's separate limit."
  }
}
run "spot_buffer_with_flexible_sizes" {
  command = plan
  variables { enable_spare_buffer = true }
  assert {
    condition     = length(kubernetes_manifest.buffer) == 1 && output.review_manifests.buffer.spec.replicas == 30 && output.review_manifests.buffer.spec.limits.cpu == "240"
    error_message = "Use 30 workload slots, with limits derived from the slot requests."
  }
  assert {
    condition     = toset([for s in output.review_manifests.nodeclass.spec.shapeConfigs : s.ocpus]) == toset([8, 16, 32])
    error_message = "Keep all three approved OCPU sizes eligible."
  }
  assert {
    condition     = output.review_manifests.slot_template.template.spec.nodeSelector["karpenter.sh/capacity-type"] == "spot" && !contains(keys(output.review_manifests.example_job.spec.template.spec.nodeSelector), "karpenter.sh/capacity-type")
    error_message = "Idle spare capacity must use only Spot; real work must permit on-demand fallback."
  }
  assert {
    condition     = output.review_manifests.nodepools.spot.spec.weight > output.review_manifests.nodepools["on-demand"].spec.weight && length(output.review_manifests.nodepools.spot.spec.template.spec.taints) == 2 && length(output.review_manifests.example_job.spec.template.spec.tolerations) == 2
    error_message = "Prefer Spot and include OCI's required preemptible taint and workload tolerations."
  }
}
run "buffer_over_budget_rejected" {
  command = plan
  variables {
    enable_spare_buffer = true
    spare_ocpus         = 4000
  }
  expect_failures = [terraform_data.capacity_checks]
}
run "unsplittable_large_pod_rejected" {
  command = plan
  variables { slot_ocpus = 50 }
  expect_failures = [terraform_data.capacity_checks]
}
run "fallback_can_be_disabled" {
  command = plan
  variables { enable_on_demand_fallback = false }
  assert {
    condition     = length(output.review_manifests.nodepools) == 1 && output.spare_target.maximum_configured_ocpus_across_pools == 320
    error_message = "Removing fallback must remove its capacity allowance as well."
  }
}
run "wrong_kubernetes_context_rejected" {
  command = plan
  variables { kubeconfig_context = "another-cluster" }
  expect_failures = [terraform_data.capacity_checks]
}
run "missing_alpha_feature_rejected" {
  command = plan
  variables {
    enable_spare_buffer = true
    platform = {
      cluster_ocid                    = "ocid1.cluster.oc1.iad.fixture"
      compartment_ocid                = "ocid1.compartment.oc1..fixture"
      region                          = "us-ashburn-1"
      node_subnet_ocid                = "ocid1.subnet.oc1.iad.nodefixture"
      pod_subnet_ocid                 = "ocid1.subnet.oc1.iad.podfixture"
      oke_image_ocid                  = "ocid1.image.oc1.iad.fixture"
      availability_zones              = ["US-ASHBURN-AD-1"]
      name_prefix                     = "customer-batch"
      capacity_buffer_feature_enabled = false
    }
  }
  expect_failures = [terraform_data.capacity_checks]
}
run "fifty_ocpus_rounds_up_to_whole_slots" {
  command = plan
  variables {
    enable_spare_buffer = true
    spare_ocpus         = 50
  }
  assert {
    condition     = output.spare_target.target_ocpus == 50 && output.spare_target.workload_slots == 13 && output.spare_target.effective_spare_ocpus_before_system_overhead == 52 && output.spare_target.rounding_extra_ocpus == 2 && output.spare_target.requested_memory_gib == 52
    error_message = "50 OCPUs must round UP to thirteen 4-OCPU/4-GiB slots (52 OCPUs)."
  }
  assert {
    condition     = output.review_manifests.buffer.spec.replicas == 13 && output.review_manifests.buffer.spec.limits.cpu == "104"
    error_message = "The adapter must translate 52 OCPUs to 104 native Kubernetes CPUs."
  }
}
run "one_hundred_ocpus_translates_to_native_api_units" {
  command = plan
  variables {
    enable_spare_buffer = true
    spare_ocpus         = 100
  }
  assert {
    condition     = output.spare_target.unit == "OCPUs" && output.spare_target.target_ocpus == 100 && output.spare_target.workload_slots == 25 && output.spare_target.effective_spare_ocpus_before_system_overhead == 100 && output.spare_target.requested_memory_gib == 100 && output.review_manifests.buffer.spec.limits.cpu == "200"
    error_message = "100 OCPUs must remain OCPUs in the summary and become 200 CPU units in the Kubernetes API."
  }
}
run "custom_ocpu_pod_size_controls_rounding" {
  command = plan
  variables {
    spare_ocpus = 50
    slot_ocpus  = 2
  }
  assert {
    condition     = output.spare_target.workload_slots == 25 && output.spare_target.effective_spare_ocpus_before_system_overhead == 50 && output.spare_target.rounding_extra_ocpus == 0
    error_message = "Two-OCPU slots should satisfy a 50-OCPU target without rounding."
  }
}
run "ocpu_target_above_pool_budget_rejected" {
  command = plan
  variables {
    enable_spare_buffer = true
    spare_ocpus         = 1000
  }
  expect_failures = [terraform_data.capacity_checks]
}
run "thousand_ocpus_with_reviewed_limits_and_mixed_sizes" {
  command = plan
  variables {
    enable_spare_buffer = true
    spare_ocpus         = 1000
    spot_max_ocpus      = 1200
    spot_max_memory_gib = 1200
  }
  assert {
    condition     = output.spare_target.workload_slots == 250 && output.spare_target.effective_spare_ocpus_before_system_overhead == 1000 && output.review_manifests.buffer.spec.limits.cpu == "2000" && output.review_manifests.buffer.spec.limits.memory == "1000Gi" && toset([for s in output.review_manifests.nodeclass.spec.shapeConfigs : s.ocpus]) == toset([8, 16, 32])
    error_message = "The aggregate 1000-OCPU target must retain mixed worker eligibility and use correctly converted requests."
  }
}
run "zero_ocpu_target_rejected" {
  command = plan
  variables { spare_ocpus = 0 }
  expect_failures = [var.spare_ocpus]
}
run "negative_ocpu_target_rejected" {
  command = plan
  variables { spare_ocpus = -1 }
  expect_failures = [var.spare_ocpus]
}
run "unsupported_pod_ocpu_precision_rejected" {
  command = plan
  variables { slot_ocpus = 0.0001 }
  expect_failures = [var.slot_ocpus]
}
run "retired_unit_selector_rejected" {
  command = plan
  variables { spare_capacity = { amount = 100, unit = "cores" } }
  expect_failures = [var.spare_capacity]
}
run "retired_slot_target_rejected" {
  command = plan
  variables { spare_workload_slots = 40 }
  expect_failures = [var.spare_workload_slots]
}
run "retired_pod_vcpu_input_rejected" {
  command = plan
  variables { slot_cpu_vcpus = 8 }
  expect_failures = [var.slot_cpu_vcpus]
}
