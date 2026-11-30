variable "platform" {
  description = "Verified inputs exported by stage 01. Do not put OCI credentials here."
  type = object({
    cluster_ocid                    = string
    compartment_ocid                = string
    region                          = string
    node_subnet_ocid                = string
    pod_subnet_ocid                 = string
    oke_image_ocid                  = string
    availability_zones              = list(string)
    name_prefix                     = string
    capacity_buffer_feature_enabled = bool
  })
}
variable "kubeconfig_path" { type = string }
variable "kubeconfig_context" { type = string }
variable "shape_families" {
  type        = list(string)
  default     = ["VM.Standard.E5.Flex"]
  description = "Eligible amd64 preemptible-capable families. Additional families require image/shape/region validation."
  validation {
    condition     = length(var.shape_families) > 0 && alltrue([for s in var.shape_families : contains(["VM.Standard.E3.Flex", "VM.Standard.E4.Flex", "VM.Standard.E5.Flex", "VM.Standard.E6.Flex"], s)])
    error_message = "Use validated E3/E4/E5/E6 Flex amd64 shape families."
  }
}
variable "shape_configs" {
  type = list(object({ ocpus = number, memory_gb = number }))
  default = [
    { ocpus = 8, memory_gb = 8 },
    { ocpus = 16, memory_gb = 16 },
    { ocpus = 32, memory_gb = 32 }
  ]
  validation {
    condition     = length(var.shape_configs) > 0 && alltrue([for s in var.shape_configs : s.ocpus >= 1 && s.ocpus <= 104 && floor(s.ocpus) == s.ocpus && s.memory_gb >= s.ocpus && s.memory_gb <= s.ocpus * 16])
    error_message = "Use whole OCPUs (1-104), with 1-16 GB per OCPU. Also verify each selected OCI family's exact limits."
  }
}
variable "ssh_public_key" {
  type        = string
  default     = ""
  description = "Optional public key text only. Never supply a private key or path to it."
  validation {
    condition     = var.ssh_public_key == "" || can(regex("^(ssh-rsa|ssh-ed25519|ecdsa-sha2-[^ ]+) [A-Za-z0-9+/=]+( .*)?$", trimspace(var.ssh_public_key)))
    error_message = "Supply a single OpenSSH public key, or leave empty."
  }
}
variable "max_pods_per_node" {
  type    = number
  default = 16
  validation {
    condition     = var.max_pods_per_node >= 10 && var.max_pods_per_node <= 16 && floor(var.max_pods_per_node) == var.max_pods_per_node
    error_message = "This profile uses 10-16 pods per node, including DaemonSets. Review CNI/IP capacity before increasing it."
  }
}
variable "spot_max_ocpus" {
  type        = number
  default     = 320
  description = "Spot NodePool CPU limit expressed in OCI OCPUs; converted to twice as many Kubernetes CPUs for amd64. Eventually consistent."
  validation {
    condition     = var.spot_max_ocpus >= 32 && floor(var.spot_max_ocpus) == var.spot_max_ocpus
    error_message = "Specify at least 32 whole OCPUs."
  }
}
variable "spot_max_memory_gib" {
  type    = number
  default = 320
  validation {
    condition     = var.spot_max_memory_gib >= 32
    error_message = "Specify at least 32 GiB."
  }
}
variable "enable_on_demand_fallback" {
  type    = bool
  default = true
}
variable "on_demand_max_ocpus" {
  type    = number
  default = 64
  validation {
    condition     = var.on_demand_max_ocpus >= 32 && floor(var.on_demand_max_ocpus) == var.on_demand_max_ocpus
    error_message = "Specify at least 32 whole OCPUs."
  }
}
variable "on_demand_max_memory_gib" {
  type    = number
  default = 64
  validation {
    condition     = var.on_demand_max_memory_gib >= 32
    error_message = "Specify at least 32 GiB."
  }
}
variable "enable_spare_buffer" {
  type        = bool
  default     = false
  description = "Enabling this creates billable workers. The buffer is Spot-only and replenishes after consumption."
}
# This is an aggregate workload capacity target, not the size/count of workers.
# Example: spare_ocpus = 1000 lets Karpenter mix eligible 8/16/32-OCPU workers.
# Default 4-OCPU/4-GiB slots require 250 slots and 1000 GiB for that target.
# Raise Spot OCPU/memory limits accordingly,
# including headroom for node overhead, active jobs and spare replenishment.
variable "spare_ocpus" {
  type        = number
  default     = 120
  description = "Aggregate workload-usable spare capacity in OCI OCPUs. Rounded UP to complete slot_ocpus-sized pods. Default 120 preserves the previous 30-slot capacity. Node overhead requires additional hardware."
  validation {
    condition     = var.spare_ocpus > 0
    error_message = "Specify a positive spare OCPU target."
  }
}
variable "slot_ocpus" {
  type        = number
  default     = 4
  description = "OCPU request per representative workload pod. The adapter converts OCPUs to Kubernetes CPU units for amd64."
  validation {
    condition     = var.slot_ocpus >= 0.0005 && floor(var.slot_ocpus * 2000) == var.slot_ocpus * 2000
    error_message = "Specify a positive pod OCPU request in increments of 0.0005 (one Kubernetes millicpu on amd64)."
  }
}
# Retired-input guards keep older tfvars files from silently selecting a new default.
variable "spare_capacity" {
  type        = any
  default     = null
  description = "Retired. Use spare_ocpus; no unit selector is needed."
  validation {
    condition     = var.spare_capacity == null
    error_message = "Replace spare_capacity with spare_ocpus. Old ocpus amounts are unchanged; old cores amounts divide by 2; old workload_slots multiply by the per-slot OCPUs."
  }
}
variable "spare_workload_slots" {
  type        = number
  default     = null
  description = "Retired. Express the aggregate spare target as spare_ocpus."
  validation {
    condition     = var.spare_workload_slots == null
    error_message = "Replace spare_workload_slots with spare_ocpus = old slot count * slot_ocpus."
  }
}
variable "slot_cpu_vcpus" {
  type        = number
  default     = null
  description = "Retired. Use slot_ocpus instead."
  validation {
    condition     = var.slot_cpu_vcpus == null
    error_message = "Replace slot_cpu_vcpus with slot_ocpus = old vCPU value / 2 for this amd64 profile."
  }
}
variable "slot_memory_gib" {
  type    = number
  default = 4
  validation {
    condition     = var.slot_memory_gib > 0
    error_message = "Pod memory requests must be positive."
  }
}
variable "consolidate_after" {
  type        = string
  default     = "5m"
  description = "Delay before consolidating empty capacity; the active buffer maintains its spare target."
}
