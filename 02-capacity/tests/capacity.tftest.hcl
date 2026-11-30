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
    enable_spare_buffer  = true
    spare_workload_slots = 1000
  }
  expect_failures = [terraform_data.capacity_checks]
}
run "unsplittable_large_pod_rejected" {
  command = plan
  variables { slot_cpu_vcpus = 100 }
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
