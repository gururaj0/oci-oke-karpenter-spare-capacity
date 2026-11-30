# All providers are mocked. These plans make no OCI/Kubernetes API calls.
mock_provider "oci" {
  mock_data "oci_identity_region_subscriptions" {
    defaults = { region_subscriptions = [{ region_name = "us-ashburn-1", region_key = "IAD", is_home_region = true }] }
  }
  mock_data "oci_identity_regions" {
    defaults = { regions = [{ key = "IAD", name = "us-ashburn-1" }] }
  }
  mock_data "oci_identity_compartments" {
    defaults = { compartments = [{ id = "ocid1.compartment.oc1..fixture", name = "Customer", state = "ACTIVE" }] }
  }
  mock_data "oci_containerengine_cluster" {
    defaults = {
      type                        = "ENHANCED_CLUSTER"
      state                       = "ACTIVE"
      compartment_id              = "ocid1.compartment.oc1..fixture"
      vcn_id                      = "ocid1.vcn.oc1.iad.fixture"
      endpoints                   = [{ private_endpoint = "10.0.0.10:6443" }]
      cluster_pod_network_options = [{ cni_type = "OCI_VCN_IP_NATIVE" }]
    }
  }
  mock_data "oci_core_vcn" {
    defaults = { id = "ocid1.vcn.oc1.iad.fixture", compartment_id = "ocid1.compartment.oc1..fixture" }
  }
  mock_data "oci_core_subnet" {
    defaults = {
      vcn_id                     = "ocid1.vcn.oc1.iad.fixture"
      compartment_id             = "ocid1.compartment.oc1..fixture"
      state                      = "AVAILABLE"
      prohibit_public_ip_on_vnic = true
      availability_domain        = ""
    }
  }
  mock_data "oci_core_image" {
    defaults = { state = "AVAILABLE" }
  }
}
mock_provider "oci" { alias = "identity" }
mock_provider "helm" {}
variables {
  tenancy_ocid              = "ocid1.tenancy.oc1..fixture"
  compartment_name          = "Customer"
  expected_compartment_ocid = "ocid1.compartment.oc1..fixture"
  cluster_ocid              = "ocid1.cluster.oc1.iad.fixture"
  node_subnet_ocid          = "ocid1.subnet.oc1.iad.nodefixture"
  pod_subnet_ocid           = "ocid1.subnet.oc1.iad.podfixture"
  oke_image_ocid            = "ocid1.image.oc1.iad.fixture"
  availability_zones        = ["US-ASHBURN-AD-1"]
  kubeconfig_path           = "tests/kubeconfig.yaml"
  kubeconfig_context        = "mocked"
}
run "controller_only_default" {
  command = plan
  assert {
    condition     = output.helm_values.settings.featureGates.capacityBuffer == false
    error_message = "Alpha buffer controller must be opt-in."
  }
  assert {
    condition     = output.helm_values.controller.env[1].value == "us-ashburn-1" && output.helm_values.settings.apiserverEndpoint == "10.0.0.10"
    error_message = "Resolve region and private API address from the existing cluster."
  }
  assert {
    condition     = length(oci_identity_policy.kpo) == 1 && output.helm_values.replicaCount == 2 && output.helm_values.priorityClassName == ""
    error_message = "Install scoped IAM and two stable controllers without elevated pod priority."
  }
}
run "wrong_compartment_rejected" {
  command = plan
  variables { expected_compartment_ocid = "ocid1.compartment.oc1..wrong" }
  expect_failures = [terraform_data.verified_platform]
}
run "basic_cluster_rejected" {
  command = plan
  override_data {
    target = data.oci_containerengine_cluster.existing
    values = {
      type                        = "BASIC_CLUSTER"
      state                       = "ACTIVE"
      compartment_id              = "ocid1.compartment.oc1..fixture"
      vcn_id                      = "ocid1.vcn.oc1.iad.fixture"
      endpoints                   = [{ private_endpoint = "10.0.0.10:6443" }]
      cluster_pod_network_options = [{ cni_type = "OCI_VCN_IP_NATIVE" }]
    }
  }
  expect_failures = [terraform_data.verified_platform]
}
run "unconfirmed_external_iam_rejected" {
  command = plan
  variables { create_iam_policy = false }
  expect_failures = [terraform_data.verified_platform]
}
run "wrong_kubernetes_context_rejected" {
  command = plan
  variables { kubeconfig_context = "another-cluster" }
  expect_failures = [terraform_data.verified_platform]
}
run "ambiguous_compartment_rejected" {
  command = plan
  override_data {
    target = data.oci_identity_compartments.named
    values = { compartments = [
      { id = "ocid1.compartment.oc1..fixture", name = "Customer", state = "ACTIVE" },
      { id = "ocid1.compartment.oc1..other", name = "Customer", state = "ACTIVE" }
    ] }
  }
  expect_failures = [terraform_data.verified_platform]
}
