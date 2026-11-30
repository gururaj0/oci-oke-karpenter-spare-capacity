terraform {
  required_version = ">= 1.9, < 2.0"
  required_providers {
    oci  = { source = "oracle/oci", version = "~> 7.26" }
    helm = { source = "hashicorp/helm", version = "~> 3.1" }
  }
}

# Reuse the customer's existing OCI SDK/CLI profile; no API keys in Terraform.
provider "oci" {
  config_file_profile = var.oci_profile
}

# IAM is global; create its policy in the tenancy home region. Regional cluster
# discovery and all workers remain in the existing profile's region.
provider "oci" {
  alias               = "identity"
  config_file_profile = var.oci_profile
  region              = one([for r in data.oci_identity_region_subscriptions.existing.region_subscriptions : r.region_name if r.is_home_region])
}

provider "helm" {
  kubernetes = {
    config_path    = pathexpand(var.kubeconfig_path)
    config_context = var.kubeconfig_context
  }
}
