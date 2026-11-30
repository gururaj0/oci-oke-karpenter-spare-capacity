locals {
  spare_unit              = var.spare_capacity == null ? "workload_slots" : var.spare_capacity.unit
  spare_amount            = var.spare_capacity == null ? var.spare_workload_slots : var.spare_capacity.amount
  spare_target_cpus       = local.spare_unit == "workload_slots" ? local.spare_amount * var.slot_cpu_vcpus : local.spare_amount * (local.spare_unit == "ocpus" ? 2 : 1)
  spare_slots             = local.spare_unit == "workload_slots" ? local.spare_amount : ceil(local.spare_target_cpus / var.slot_cpu_vcpus)
  spare_buffer_cpus       = local.spare_slots * var.slot_cpu_vcpus
  spare_buffer_memory_gib = local.spare_slots * var.slot_memory_gib
  kubeconfig              = yamldecode(file(pathexpand(var.kubeconfig_path)))
  kube_context            = try(one([for c in local.kubeconfig.contexts : c.context if c.name == var.kubeconfig_context]), null)
  kube_user               = try(one([for u in local.kubeconfig.users : u.user if u.name == local.kube_context.user]), null)
  kube_exec_args          = try(local.kube_user.exec.args, [])
  kube_cluster_id         = try(local.kube_exec_args[index(local.kube_exec_args, "--cluster-id") + 1], "")
  name                    = var.platform.name_prefix
  labels                  = { "app.kubernetes.io/part-of" = local.name }
  pool_label              = "capacity-profile"
  isolation_taint         = { key = local.pool_label, value = local.name, effect = "NoSchedule" }
  spot_taint              = { key = "oci.oraclecloud.com/oke-is-preemptible", value = "present", effect = "NoSchedule" }
  tolerations             = [for t in [local.isolation_taint, local.spot_taint] : merge(t, { operator = "Equal" })]
  pools = merge(
    { spot = { capacity_type = "spot", weight = 100, ocpus = var.spot_max_ocpus, memory = var.spot_max_memory_gib } },
    var.enable_on_demand_fallback ? { "on-demand" = { capacity_type = "on-demand", weight = 10, ocpus = var.on_demand_max_ocpus, memory = var.on_demand_max_memory_gib } } : {}
  )
  nodeclass = {
    apiVersion = "oci.oraclecloud.com/v1beta1"
    kind       = "OCINodeClass"
    metadata   = { name = local.name, labels = local.labels }
    spec = merge({
      nodeCompartmentId = var.platform.compartment_ocid
      shapeConfigs      = [for s in var.shape_configs : { ocpus = s.ocpus, memoryInGbs = s.memory_gb }]
      freeformTags      = { "capacity-profile" = local.name, "managed-by" = "terraform-kpo" }
      kubeletConfig     = { maxPods = var.max_pods_per_node }
      volumeConfig = { bootVolumeConfig = {
        sizeInGBs   = 50
        imageConfig = { imageType = "OKEImage", imageId = var.platform.oke_image_ocid }
      } }
      networkConfig = {
        primaryVnicConfig = {
          assignPublicIp = false
          subnetConfig   = { subnetId = var.platform.node_subnet_ocid }
        }
        secondaryVnicConfigs = [{
          subnetConfig = { subnetId = var.platform.pod_subnet_ocid }
          ipCount      = var.max_pods_per_node
        }]
      }
    }, var.ssh_public_key == "" ? {} : { sshAuthorizedKeys = [trimspace(var.ssh_public_key)] })
  }
  nodepools = { for key, pool in local.pools : key => {
    apiVersion = "karpenter.sh/v1"
    kind       = "NodePool"
    metadata   = { name = "${local.name}-${key}", labels = local.labels }
    spec = {
      weight = pool.weight
      limits = { cpu = tostring(pool.ocpus * 2), memory = "${pool.memory}Gi" }
      template = {
        metadata = { labels = { (local.pool_label) = local.name } }
        spec = {
          expireAfter            = "720h"
          terminationGracePeriod = "10m"
          taints                 = concat([local.isolation_taint], key == "spot" ? [local.spot_taint] : [])
          nodeClassRef           = { group = "oci.oraclecloud.com", kind = "OCINodeClass", name = local.name }
          requirements = [
            { key = "karpenter.sh/capacity-type", operator = "In", values = [pool.capacity_type] },
            { key = "oci.oraclecloud.com/instance-shape", operator = "In", values = var.shape_families },
            { key = "kubernetes.io/arch", operator = "In", values = ["amd64"] },
            { key = "kubernetes.io/os", operator = "In", values = ["linux"] },
            { key = "topology.kubernetes.io/zone", operator = "In", values = var.platform.availability_zones }
          ]
        }
      }
      disruption = {
        consolidationPolicy = "WhenEmpty"
        consolidateAfter    = var.consolidate_after
        budgets             = [{ nodes = "10%" }]
      }
    }
  } }
  # Buffer placeholders can use ONLY Spot; they cannot fill the on-demand pool.
  # Real jobs omit this capacity-type selector and can use either eligible pool.
  slot_template = {
    apiVersion = "v1"
    kind       = "PodTemplate"
    metadata   = { name = "${local.name}-slot", namespace = local.name, labels = local.labels }
    template = {
      metadata = { labels = local.labels }
      spec = {
        nodeSelector = { (local.pool_label) = local.name, "karpenter.sh/capacity-type" = "spot" }
        tolerations  = local.tolerations
        containers = [{
          name      = "slot"
          image     = "registry.k8s.io/pause:3.10"
          resources = { requests = { cpu = tostring(var.slot_cpu_vcpus), memory = "${var.slot_memory_gib}Gi" } }
        }]
      }
    }
  }
  buffer = {
    apiVersion = "autoscaling.x-k8s.io/v1beta1"
    kind       = "CapacityBuffer"
    metadata   = { name = "${local.name}-spare", namespace = local.name, labels = local.labels }
    spec = {
      provisioningStrategy = "buffer.x-k8s.io/active-capacity"
      podTemplateRef       = { name = local.slot_template.metadata.name }
      replicas             = local.spare_slots
      limits = {
        cpu    = tostring(local.spare_buffer_cpus)
        memory = "${local.spare_buffer_memory_gib}Gi"
      }
    }
  }
  example_job = {
    apiVersion = "batch/v1"
    kind       = "Job"
    metadata   = { name = "${local.name}-example", namespace = local.name, labels = local.labels }
    spec = {
      parallelism             = 30
      completions             = 30
      backoffLimit            = 0
      activeDeadlineSeconds   = 600
      ttlSecondsAfterFinished = 300
      template = {
        metadata = { labels = local.labels }
        spec = {
          restartPolicy                 = "Never"
          terminationGracePeriodSeconds = 10
          nodeSelector                  = { (local.pool_label) = local.name }
          tolerations                   = local.tolerations
          containers = [{
            name    = "example"
            image   = "docker.io/library/busybox:1.37.0"
            command = ["sh", "-c", "echo 'replace this with the customer batch task'; sleep 120"]
            resources = {
              requests = { cpu = tostring(var.slot_cpu_vcpus), memory = "${var.slot_memory_gib}Gi" }
              limits   = { cpu = tostring(var.slot_cpu_vcpus), memory = "${var.slot_memory_gib}Gi" }
            }
          }]
        }
      }
    }
  }
}

resource "terraform_data" "capacity_checks" {
  lifecycle {
    precondition {
      condition     = var.spare_capacity == null || var.spare_workload_slots == 30
      error_message = "Choose spare_capacity or a non-default legacy spare_workload_slots, not both."
    }
    precondition {
      condition     = local.kube_cluster_id == var.platform.cluster_ocid && try(basename(local.kube_user.exec.command), "") == "oci"
      error_message = "The explicit kubeconfig context must use OCI CLI exec authentication for the stage-01 cluster OCID."
    }
    precondition {
      condition     = !var.enable_spare_buffer || var.platform.capacity_buffer_feature_enabled
      error_message = "Enable the alpha capacityBuffer feature in stage 01 and re-export platform inputs first."
    }
    precondition {
      condition     = anytrue([for s in var.shape_configs : var.slot_cpu_vcpus < s.ocpus * 2 && var.slot_memory_gib < s.memory_gb])
      error_message = "A representative pod must fit at least one configured node size with room for system overhead. Also check actual DaemonSet requests."
    }
    precondition {
      condition     = !var.enable_spare_buffer || (local.spare_buffer_cpus <= var.spot_max_ocpus * 2 && local.spare_buffer_memory_gib <= var.spot_max_memory_gib)
      error_message = "Buffer requests exceed the Spot pool limits even before system overhead and real workloads."
    }
    precondition {
      condition     = alltrue([for s in var.shape_configs : s.ocpus <= var.spot_max_ocpus && s.memory_gb <= var.spot_max_memory_gib && (!var.enable_on_demand_fallback || (s.ocpus <= var.on_demand_max_ocpus && s.memory_gb <= var.on_demand_max_memory_gib))])
      error_message = "Each allowed shape configuration must fit the configured pool limits."
    }
  }
}
resource "kubernetes_namespace_v1" "batch" {
  metadata {
    name   = local.name
    labels = merge(local.labels, { "pod-security.kubernetes.io/enforce" = "baseline" })
  }
  depends_on = [terraform_data.capacity_checks]
}
resource "kubernetes_manifest" "nodeclass" {
  manifest   = local.nodeclass
  depends_on = [terraform_data.capacity_checks]
}
resource "kubernetes_manifest" "nodepool" {
  for_each   = local.nodepools
  manifest   = each.value
  depends_on = [kubernetes_manifest.nodeclass]
}
resource "kubernetes_manifest" "slot_template" {
  manifest   = local.slot_template
  depends_on = [kubernetes_namespace_v1.batch, terraform_data.capacity_checks]
}
resource "kubernetes_manifest" "buffer" {
  count      = var.enable_spare_buffer ? 1 : 0
  manifest   = local.buffer
  depends_on = [kubernetes_manifest.slot_template, kubernetes_manifest.nodepool]
}
