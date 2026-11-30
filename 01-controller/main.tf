data "oci_identity_regions" "current" {}
data "oci_identity_region_subscriptions" "existing" { tenancy_id = var.tenancy_ocid }
data "oci_identity_compartments" "named" {
  compartment_id            = var.tenancy_ocid
  compartment_id_in_subtree = true
  access_level              = "ACCESSIBLE"
  filter {
    name   = "name"
    values = [var.compartment_name]
  }
}
data "oci_containerengine_cluster" "existing" { cluster_id = var.cluster_ocid }
data "oci_core_vcn" "existing" { vcn_id = data.oci_containerengine_cluster.existing.vcn_id }
data "oci_core_subnet" "node" { subnet_id = var.node_subnet_ocid }
data "oci_core_subnet" "pod" { subnet_id = var.pod_subnet_ocid }
data "oci_core_image" "worker" { image_id = var.oke_image_ocid }

locals {
  kubeconfig           = yamldecode(file(pathexpand(var.kubeconfig_path)))
  kube_context         = try(one([for c in local.kubeconfig.contexts : c.context if c.name == var.kubeconfig_context]), null)
  kube_user            = try(one([for u in local.kubeconfig.users : u.user if u.name == local.kube_context.user]), null)
  kube_exec_args       = try(local.kube_user.exec.args, [])
  kube_cluster_id      = try(local.kube_exec_args[index(local.kube_exec_args, "--cluster-id") + 1], "")
  matches              = [for c in data.oci_identity_compartments.named.compartments : c if c.state == "ACTIVE"]
  principal            = "request.principal.type = 'workload', request.principal.namespace = '${var.controller_namespace}', request.principal.service_account = '${var.controller_service_account}', request.principal.cluster_id = '${var.cluster_ocid}'"
  worker_permissions   = ["manage instance-family", "manage volumes", "manage volume-attachments", "inspect compartments"]
  network_compartments = toset([data.oci_core_subnet.node.compartment_id, data.oci_core_subnet.pod.compartment_id, data.oci_core_vcn.existing.compartment_id])
  iam_statements = concat(
    [for permission in local.worker_permissions : "Allow any-user to ${permission} in compartment id ${var.expected_compartment_ocid} where all {${local.principal}}"],
    [for compartment in local.network_compartments : "Allow any-user to manage virtual-network-family in compartment id ${compartment} where all {${local.principal}}"],
    ["Allow any-user to {CLUSTER_JOIN} in compartment id ${data.oci_containerengine_cluster.existing.compartment_id} where all {request.principal.type = 'instance', request.principal.compartment.id = '${var.expected_compartment_ocid}', target.cluster.id = '${var.cluster_ocid}'}"]
  )
  # The API object returns address:port. This package supports IPv4 VCN-native OKE.
  api_address = var.api_server_endpoint_override != null ? var.api_server_endpoint_override : split(":", data.oci_containerengine_cluster.existing.endpoints[0].private_endpoint)[0]
  # OCI provider region is resolved from the existing profile, without printing credentials.
  region_key = regex("^ocid1\\.cluster\\.oc1\\.([^.]+)\\.", var.cluster_ocid)[0]
  region     = one([for r in data.oci_identity_regions.current.regions : r.name if lower(r.key) == local.region_key])
  chart_values = {
    replicaCount      = 2
    fullnameOverride  = var.controller_release
    priorityClassName = ""
    serviceAccount    = { name = var.controller_service_account }
    nodeSelector      = var.controller_node_selector
    controller = {
      env = [
        { name = "OCI_RESOURCE_PRINCIPAL_VERSION", value = "2.2" },
        { name = "OCI_REGION", value = local.region }
      ]
      resources = {
        requests = { cpu = "500m", memory = "512Mi", "ephemeral-storage" = "256Mi" }
        limits   = { cpu = "1", memory = "1Gi", "ephemeral-storage" = "1Gi" }
      }
    }
    settings = {
      clusterCompartmentId = data.oci_containerengine_cluster.existing.compartment_id
      vcnCompartmentId     = data.oci_core_vcn.existing.compartment_id
      apiserverEndpoint    = local.api_address
      ociVcnIpNative       = true
      ipFamilies           = ["IPv4"]
      batchMaxDuration     = "10s"
      batchIdleDuration    = "1s"
      featureGates         = { capacityBuffer = var.enable_capacity_buffer_feature }
    }
  }
}

resource "terraform_data" "verified_platform" {
  lifecycle {
    precondition {
      condition     = local.kube_cluster_id == var.cluster_ocid && try(basename(local.kube_user.exec.command), "") == "oci"
      error_message = "The explicit kubeconfig context must use OCI CLI exec authentication for this exact cluster OCID."
    }
    precondition {
      condition     = length(local.matches) == 1 && try(one(local.matches).id, "") == var.expected_compartment_ocid
      error_message = "The compartment name must resolve to exactly one active compartment and match the confirmed OCID."
    }
    precondition {
      condition     = data.oci_containerengine_cluster.existing.type == "ENHANCED_CLUSTER" && data.oci_containerengine_cluster.existing.state == "ACTIVE" && data.oci_containerengine_cluster.existing.compartment_id == var.expected_compartment_ocid
      error_message = "An ACTIVE Enhanced OKE cluster in the confirmed compartment is required."
    }
    precondition {
      condition     = alltrue([for s in [data.oci_core_subnet.node, data.oci_core_subnet.pod] : s.vcn_id == data.oci_core_vcn.existing.id && s.state == "AVAILABLE" && s.prohibit_public_ip_on_vnic])
      error_message = "Both subnets must be AVAILABLE private subnets in the cluster VCN."
    }
    precondition {
      condition = alltrue([for s in [data.oci_core_subnet.node, data.oci_core_subnet.pod] :
        coalesce(s.availability_domain, "regional") == "regional" ||
        (length(var.availability_zones) == 1 && endswith(coalesce(s.availability_domain, "regional"), var.availability_zones[0]))
      ])
      error_message = "AD-specific subnets must match the single selected zone; multiple zones require regional subnets."
    }
    precondition {
      condition     = data.oci_core_image.worker.state == "AVAILABLE" && length(local.api_address) > 0
      error_message = "Worker image must be AVAILABLE and a reachable private API address must be configured."
    }
    precondition {
      condition     = try(data.oci_containerengine_cluster.existing.cluster_pod_network_options[0].cni_type, "") == "OCI_VCN_IP_NATIVE"
      error_message = "This package targets IPv4 OKE with OCI VCN-native pod networking."
    }
    precondition {
      condition     = var.create_iam_policy || var.existing_iam_confirmed
      error_message = "Install the emitted IAM policy first, or allow this stage to create it."
    }
  }
}

resource "oci_identity_policy" "kpo" {
  provider       = oci.identity
  count          = var.create_iam_policy ? 1 : 0
  compartment_id = var.tenancy_ocid
  name           = "${var.name_prefix}-kpo"
  description    = "KPO workload identity scoped to the existing customer cluster and worker/network compartments"
  statements     = local.iam_statements
  depends_on     = [terraform_data.verified_platform]
}

resource "helm_release" "kpo" {
  name             = var.controller_release
  namespace        = var.controller_namespace
  create_namespace = true
  chart            = "${path.module}/../vendor/karpenter-1.5.0.tgz"
  version          = "1.5.0"
  values           = [yamlencode(local.chart_values)]
  atomic           = true
  wait             = true
  timeout          = 600
  skip_crds        = false
  depends_on       = [terraform_data.verified_platform, oci_identity_policy.kpo]
  lifecycle {
    precondition {
      condition     = filesha256("${path.module}/../vendor/karpenter-1.5.0.tgz") == "8650596b4137ac16ac0c798cc1624b63c675f6e333c5ccc5bddd3884211cceb8"
      error_message = "Vendored KPO chart differs from the pinned official chart digest."
    }
  }
}
