variable "oci_profile" {
  type        = string
  default     = "DEFAULT"
  description = "Existing OCI profile, including its region. The provider does not override the region."
}
variable "tenancy_ocid" { type = string }
variable "compartment_name" { type = string }
variable "expected_compartment_ocid" {
  type        = string
  description = "Independently confirmed compartment OCID; must match the unique active name lookup."
}
variable "cluster_ocid" { type = string }
variable "node_subnet_ocid" { type = string }
variable "pod_subnet_ocid" { type = string }
variable "oke_image_ocid" {
  type        = string
  description = "An OKE pre-baked amd64 Oracle Linux image compatible with this cluster's Kubernetes version."
}
variable "availability_zones" {
  type        = list(string)
  description = "OKE zone labels, e.g. US-ASHBURN-AD-1. Regional subnets are required for multiple zones."
  validation {
    condition     = length(var.availability_zones) > 0
    error_message = "Specify at least one availability zone."
  }
}
variable "kubeconfig_path" { type = string }
variable "kubeconfig_context" { type = string }
variable "name_prefix" {
  type    = string
  default = "customer-batch"
  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{0,38}[a-z0-9]$", var.name_prefix))
    error_message = "Use a lowercase DNS label, 2-40 characters."
  }
}
variable "controller_namespace" {
  type    = string
  default = "karpenter-system"
}
variable "controller_release" {
  type    = string
  default = "karpenter"
}
variable "controller_service_account" {
  type    = string
  default = "karpenter"
}
variable "controller_node_selector" {
  type        = map(string)
  default     = { "kubernetes.io/os" = "linux" }
  description = "Select existing stable workers. Chart affinity also excludes Karpenter-managed nodes."
}
variable "enable_capacity_buffer_feature" {
  type        = bool
  default     = false
  description = "Opt in to KPO's alpha CapacityBuffer controller. Does not create a buffer or workers."
}
variable "create_iam_policy" {
  type        = bool
  default     = true
  description = "False if the IAM administrator installs the emitted statements separately."
}
variable "existing_iam_confirmed" {
  type        = bool
  default     = false
  description = "When create_iam_policy=false, confirm the emitted IAM statements are already installed."
}
variable "api_server_endpoint_override" {
  type        = string
  default     = null
  nullable    = true
  description = "Optional private IPv4 API address, without scheme or port, reachable by workers; never a localhost SSH tunnel."
}
