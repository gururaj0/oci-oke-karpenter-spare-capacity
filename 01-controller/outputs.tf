output "verified_compartment" {
  value = { name = var.compartment_name, ocid = var.expected_compartment_ocid }
}
output "iam_statements" { value = local.iam_statements }
output "helm_values" { value = local.chart_values }
output "capacity_inputs" {
  description = "Write with terraform output -json capacity_inputs > ../02-capacity/platform.auto.tfvars.json"
  value = {
    platform = {
      tenancy_ocid                    = var.tenancy_ocid
      compartment_name                = var.compartment_name
      cluster_ocid                    = var.cluster_ocid
      compartment_ocid                = var.expected_compartment_ocid
      region                          = local.region
      node_subnet_ocid                = var.node_subnet_ocid
      pod_subnet_ocid                 = var.pod_subnet_ocid
      oke_image_ocid                  = var.oke_image_ocid
      availability_zones              = var.availability_zones
      name_prefix                     = var.name_prefix
      capacity_buffer_feature_enabled = var.enable_capacity_buffer_feature
    }
  }
  depends_on = [helm_release.kpo]
}
