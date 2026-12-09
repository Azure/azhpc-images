# =============================================================================
# HPC Image Builder - Variables
# =============================================================================
# All variable definitions for HPC image builds
# 
# This Packer configuration allows you to build Azure HPC images using the
# same scripts used for official Azure Marketplace HPC images.
# =============================================================================

variable "iso_format_start_time" {
  type        = string
  description = "ISO format start time (e.g., 2024-02-05T10:02:00Z), optionally passed from pipeline for tracking purposes"
  default     = env("ISO_FORMAT_START_TIME")
}
locals {
  iso_format_start_time = coalesce(var.iso_format_start_time, timestamp())
}

variable "os_family" {
  type        = string
  description = "OS family: ubuntu, alma, rocky, rhel or azurelinux"
  default     = "ubuntu"
}

variable "distro_version" {
  type        = string
  description = "Distro version (e.g., 22.04, 24.04, 26.04, 10.3, 8.10, 9.9, 3.0)"
  default     = "24.04"
}

variable "os_version" {
  type        = string
  description = "OS version consistent with internal ADO pipeline convention (ubuntu_26.04, ubuntu_24.04, ubuntu_22.04, alma8.10, alma9.9, alma10.3, rocky8.10, rocky9.8, rhel8.10, rhel9.8, azurelinux3.0)"
  default     = env("OS_VERSION")
}

locals {
  # derive os_version from os_family + distro_version if not explicitly set
  os_version       = coalesce(var.os_version, var.os_family == "ubuntu" ? "${var.os_family}_${var.distro_version}" : "${var.os_family}${var.distro_version}")
  os_version_regex = "^(?P<os_family>[a-zA-Z]+)[-_]?(?P<distro_version>[0-9]+(?:\\.[0-9]+)?)$"
  os_family        = regex(local.os_version_regex, local.os_version)["os_family"]
  distro_version   = regex(local.os_version_regex, local.os_version)["distro_version"]
  # Folder suffix for distros/ scripts. EL9 distros (AlmaLinux, Rocky, RHEL 9.*)
  # share a single `9.x` folder since their install scripts are not minor-specific.
  # All other distros pin to the minor.
  _os_script_folder_distro_version = (contains(["alma", "rocky", "rhel"], local.os_family) && can(regex("^(9|10)\\.", local.distro_version))) ? "${split(".", local.distro_version)[0]}.x" : local.distro_version
  os_script_folder_name            = "${local.os_family == "alma" ? "almalinux" : local.os_family}${local._os_script_folder_distro_version}"
}

variable "kernel_version" {
  type        = string
  description = "Kernel minor version override (e.g. 6.8, 6.14, 6.17). Leave empty for distro default LTS kernel."
  default     = env("KERNEL_VERSION")
}
locals {
  # Default LTS kernel versions per distro
  default_kernel_versions = {
    "ubuntu" = {
      "22.04" = "5.15"
      "24.04" = "6.8"
      "26.04" = "7.0"
    }
    "alma" = {
      "8.10" = "4.18"
      "9.9"  = "5.14"
      "10.3"  = "6.12"  
    }
    "rocky" = {
      "8.10" = "4.18"
      "9.8"  = "5.14"
    }
    "rhel" = {
      "8.10" = "4.18"
      "9.8"  = "5.14"
    }
    "azurelinux" = {
      "3.0" = "6.6"
    }
  }
  _kernel_version_raw = coalesce(var.kernel_version, "Default")
  kernel_version = (
    local._kernel_version_raw == "Default"
    ? try(local.default_kernel_versions[local.os_family][local.distro_version], "")
    : local._kernel_version_raw
  )
}

variable "use_ubuntu_proposed_suite" {
  type        = string
  description = "Use Proposed Suite for Kernel Installation"
  default     = env("USE_UBUNTU_PROPOSED_SUITE")
}

variable "use_ubuntu_ppa_repo" {
  type        = string
  description = "Use Kernel in Personal Package Archive (PPA) Repo"
  default     = env("USE_UBUNTU_PPA_REPO")
}

variable "ubuntu_ppa_repo_name" {
  type        = string
  description = "Kernel PPA in ppa:<owner>/<name> format; required when use_ubuntu_ppa_repo is enabled"
  default     = env("UBUNTU_PPA_REPO_NAME")
}

variable "ubuntu_ppa_kernel_patch_version" {
  type        = string
  description = "Exact kernel meta-package version from the PPA; required when use_ubuntu_ppa_repo is enabled"
  default     = env("UBUNTU_PPA_KERNEL_PATCH_VERSION")
}

locals {
  use_ubuntu_proposed_suite         = try(convert(lower(var.use_ubuntu_proposed_suite), bool), false)
  use_ubuntu_ppa_repo               = try(convert(lower(var.use_ubuntu_ppa_repo), bool), false)
  ubuntu_ppa_repo_name              = coalesce(var.ubuntu_ppa_repo_name, "None")
  ubuntu_ppa_kernel_patch_version   = coalesce(var.ubuntu_ppa_kernel_patch_version, "None")

  # Validate: if use_ubuntu_ppa_repo is true, both PPA variables must be set (not "None")
  _ppa_valid = !local.use_ubuntu_ppa_repo || (local.ubuntu_ppa_repo_name != "None" && local.ubuntu_ppa_kernel_patch_version != "None")
  _ppa_check = local._ppa_valid ? true : file("ERROR: use_ubuntu_ppa_repo is true but ubuntu_ppa_repo_name and/or ubuntu_ppa_kernel_patch_version is not set")
}

variable "target_vm_size" {
  type        = string
  description = "VM SKU to target for the image."
  default     = env("TARGET_VM_SIZE")
}

variable "build_vm_size" {
  type        = string
  description = "VM SKU to use for the build VM. Defaults to vm_size if not explicitly set, but can be set independently to e.g. a general-purpose VM SKU, at the cost of skip_validation at build time (unless it is another size of the same GPU SKU on an Azure VM target)."
  default     = env("BUILD_VM_SIZE_OPTION")
}

locals {
  target_vm_size = coalesce(var.target_vm_size, "Standard_ND96asr_v4")
  build_vm_size  = coalesce(var.build_vm_size, local.target_vm_size)
}

# Placeholder for VR SKU Name
locals {
  # Several VM sizes can share a GPU SKU (e.g. A100 40GB and 80GB).
  vm_size_gpu_sku_map = {
    "Standard_ND40rs_v2"                    = "V100"
    "Standard_ND96asr_v4"                   = "A100"
    "Standard_ND96amsr_A100_v4"             = "A100"
    "Standard_ND96isr_MI300X_v5"            = "MI300X"
    "Standard_ND128isr_NDR_GB200_v6"        = "GB200"
    "Standard_ND128isr_GB300_v6"            = "GB200"
    "ND144ISR_ETH_GB200_METAL_V6"           = "GB200"
    "Standard_ND168isr_VR_NVL72_v7"         = "VR200"
    "ND144ISR_ETH_VR200_METAL_V6"           = "VR200"
    "Standard_NC144lds_xl_RTXPRO6000BSE_v6" = "NCv6"
  }
  gpu_sku = lookup(local.vm_size_gpu_sku_map, local.target_vm_size, "A100")
  # No fallback: general-purpose or unlisted build sizes (e.g. H100 picked via
  # compatible-size scheduling) must not be treated as the target's GPU SKU.
  build_gpu_sku = lookup(local.vm_size_gpu_sku_map, local.build_vm_size, "")
  gpu_platform = (
    local.gpu_sku == "MI300X" ? "AMD" : "NVIDIA"
  )
}

variable "use_spot_instances" {
  type        = string
  description = "Whether to use spot instances for the build VM"
  default     = env("USE_SPOT_INSTANCES")
}
locals {
  use_spot_instances = try(convert(lower(var.use_spot_instances), bool), false)
}

variable "accelerated_networking" {
  type        = string
  description = "Whether to enable accelerated networking for the build VM; false or unset lets Azure decide"
  default     = env("ACCL_NW")
}
locals {
  # use platform default (i.e. omit from underlying ARM template) if not explicitly set to true
  accelerated_networking = try(convert(lower(var.accelerated_networking), bool), false) ? true : null
}

variable "ssh_username" {
  type        = string
  description = "SSH username for the build VM"
  default     = null
}
locals {
  ssh_username = coalesce(var.ssh_username, local.target_node_type == "baremetal_1p" ? "azhpcuser" : "hpcuser")
}

variable "azure_resource_group" {
  type        = string
  description = "Azure resource group where the build VM will be created"
  default     = env("RESOURCE_GRP_NAME")
}
locals {
  azure_resource_group = coalesce(var.azure_resource_group, "hpc-image-build-${substr(replace(lower(uuidv4()), "-", ""), 0, 6)}-rg")
}

variable "azure_location" {
  type        = string
  description = "Azure location for the build VM and resulting image"
  default     = env("RESOURCE_GRP_LOCATION")
}
locals {
  azure_location = coalesce(var.azure_location, "southcentralus")
}

variable "externally_managed_resource_group" {
  type        = string
  description = "Whether the resource group already exists, hence externally managed by e.g. Azure Pipelines, in which case the pipeline itself is responsible for cleanup."
  default     = false
}
locals {
  externally_managed_resource_group = try(convert(lower(var.externally_managed_resource_group), bool), false)
}

locals {
  temp_resource_group_name  = local.externally_managed_resource_group ? null : local.azure_resource_group # create rg if not externally managed
  location                  = local.externally_managed_resource_group ? null : local.azure_location       # location is only needed if Packer is creating the RG
  build_resource_group_name = local.externally_managed_resource_group ? local.azure_resource_group : null # use existing rg if externally managed
}

variable "enable_first_party_specifics" {
  type        = bool
  description = "Whether to enable first-party-specific operations, such as certain Azure tags, MDE enrollment, and internal artifacts."
  default     = false
}

variable "skip_hpc" {
  type        = bool
  description = "Whether to skip HPC-specific provisioning steps for testing purposes"
  default     = false
}

variable "skip_validation" {
  type        = bool
  description = "Skip test and health check validation. Useful for building images on general-purpose VM SKUs."
  default     = null
}
locals {
  # Validation is still meaningful when the build VM is a different size of the same GPU SKU
  # (e.g. A100 40GB vs 80GB), since tests detect the actual hardware via IMDS. Baremetal
  # targets are excluded because their build VM is an Azure VM stand-in.
  build_vm_matches_target = (
    local.build_vm_size == local.target_vm_size ||
    (startswith(local.target_node_type, "azure_vm_") && local.build_gpu_sku == local.gpu_sku)
  )
  # Skip validation if the build VM does not match the target (usually meaning using a general-purpose SKU for the build VM or building baremetal image)
  skip_validation = coalesce(var.skip_validation, !local.build_vm_matches_target || var.skip_hpc)
}

variable "public_key" {
  type        = string
  description = "additional public key to add to the build VM for SSH access"
  default     = env("PUBLIC_KEY")
}

variable "default_inline_shebang" {
  type        = string
  description = "Default shebang line for inline shell provisioners (e.g., /bin/bash -xe)"
  default     = "/bin/bash -xe"
}

variable "private_virtual_network_with_public_ip" {
  type        = bool
  description = "Whether to use a private virtual network with a public IP for the build VM."
  default     = false
}
locals {
  private_virtual_network_with_public_ip = try(convert(lower(var.private_virtual_network_with_public_ip), bool), false) || var.enable_first_party_specifics
}

variable "virtual_network_name" {
  type        = string
  description = "Name of a pre-existing virtual network to use for the build VM"
  default     = null
}

variable "virtual_network_subnet_name" {
  type        = string
  description = "Name of a pre-existing subnet within the specified virtual network to use for the build VM"
  default     = null
}

variable "virtual_network_resource_group_name" {
  type        = string
  description = "Name of the resource group containing the specified virtual network"
  default     = null
}

variable "build_requestedforemail" {
  type        = string
  description = "Email of the user who requested the build. Auto-populated in environment by Azure DevOps."
  default     = env("BUILD_REQUESTEDFOREMAIL")
}

variable "build_requestedfor" {
  type        = string
  description = "Alias of the user who requested the build. Auto-populated in environment by Azure DevOps."
  default     = env("BUILD_REQUESTEDFOR")
}

variable "build_buildid" {
  type        = string
  description = "Build ID of the current build. Auto-populated in environment by Azure DevOps."
  default     = env("BUILD_BUILDID")
}

variable "owner_alias" {
  type        = string
  description = "Your alias for Azure resource tagging"
  default     = null
}

variable "current_user" {
  type        = string
  description = "current user as specified in environment variable (Linux)"
  default     = env("USER")
}

locals {
  owner_alias = try(coalesce(
    var.owner_alias,
    var.build_requestedforemail,
    var.build_requestedfor,
    var.current_user,
  ), null)
}

# TiP (Test in Production) session - convenience variable for GB-Family SKUs
# If provided, adds 'TipNode.SessionId' tag to target specific hardware rack
variable "tip_session_id" {
  type        = string
  description = "TiP Session ID for GB-Family SKUs. Specify 'None' or leave empty for non-GB-Family SKUs."
  default     = env("TIP_SESSION_ID")
}
locals {
  tip_session_id = coalesce(var.tip_session_id, "None")
}

variable "extra_tags" {
  type        = map(string)
  description = "Additional tags to apply to all Azure resources created during the build. Useful for cost tracking, compliance, or custom metadata."
  default     = {}
}

locals {
  manual_mde_install = (
    var.enable_first_party_specifics &&
    local.os_family == "ubuntu" &&
    contains(["22.04", "24.04"], local.distro_version)
  )
  first_party_tags = var.enable_first_party_specifics ? merge({
    "OptOutOfBakedInExtensions" = "",
    "SkipASMAzSecPack"          = "true",
    # Skip CloudGov_AAD_VM policy deploying AADSSHLoginForLinux, whose handler
    # runs tdnf concurrently with Packer's dnf transactions on Azure Linux 3.
    "skip-cloudgov-SvcFabric_EntraIDAuth" = "true"
    },
    (local.tip_session_id != "None" && local.tip_session_id != null && local.tip_session_id != "") ? { "TipNode.SessionId" = local.tip_session_id } : {}
  ) : {}
  # TODO(ubuntu26.04): Remove this exclusion once MDE officially supports
  # Ubuntu 26.04. The current installer falls back to the Ubuntu 18.04
  # repository and overwrites the valid microsoft-prod.list.
  # Ubuntu 22.04/24.04 first-party builds install MDE explicitly because its
  # auto-provisioned apt update cannot wait for /var/lib/apt/lists/lock:
  # https://bugs.debian.org/cgi-bin/bugreport.cgi?bug=1069167
  mde_exclusion_tag = (
    local.manual_mde_install ||
    (local.os_family == "ubuntu" && local.distro_version == "26.04")
  ) ? { "ExcludeMdeAutoProvisioning" = "True" } : {}
  owner_tag   = (local.owner_alias != null && local.owner_alias != "") ? { "Owner" = local.owner_alias } : {}
  buildid_tag = (var.build_buildid != null && var.build_buildid != "") ? { "BuildId" = var.build_buildid } : {}
  all_tags = merge(
    local.first_party_tags,
    local.owner_tag,
    local.buildid_tag,
    var.extra_tags,
    local.mde_exclusion_tag,
  )
}

# =============================================================================
# In-Place Refresh Mode
# =============================================================================
# When refresh_mode is enabled, a previously built HPC image (from SIG) is used
# as the base instead of a marketplace image. This allows upgrading components
# in-place rather than building from scratch, dramatically reducing build time.
# =============================================================================

variable "refresh_mode" {
  type        = string
  description = "Enable in-place refresh mode: use a previous HPC image as base and upgrade components"
  default     = env("REFRESH_MODE")
}
locals {
  refresh_mode = try(convert(lower(var.refresh_mode), bool), false)
}

# Generic fix-up hook. When set, Packer runs an extra script on the build VM
# after the (possibly skipped) component provisioning and before the final
# tests. This is intended for one-off in-place-refresh fix-ups (e.g. disabling a
# service) without hardcoding the specific fix into the build definition. Only
# this generic mechanism lives on main; the specific fix-up scripts it runs
# should live on temporary branches so they don't accumulate in the repo.
variable "extra_provision_script" {
  type        = string
  description = "Optional path to an extra fix-up script to run on the build VM. Relative to the azhpc-images repo root (uploaded to the VM) or an absolute path already on the VM. Default: none."
  default     = env("EXTRA_PROVISION_SCRIPT")
}
locals {
  extra_provision_script     = var.extra_provision_script == null ? "" : trimspace(var.extra_provision_script)
  run_extra_provision_script = local.extra_provision_script != ""
}

# Skip the prerequisites script (LTS kernel install + base package updates).
# Useful for in-place refresh fix-ups that must not upgrade the kernel or any
# packages and should only run the extra provision script.
variable "skip_prerequisites" {
  type        = string
  description = "Skip the prerequisites script (LTS kernel install, package updates). Useful for in-place refresh fix-ups that should not upgrade the kernel or packages."
  default     = env("SKIP_PREREQUISITES")
}
locals {
  skip_prerequisites = try(convert(lower(var.skip_prerequisites), bool), false)
}

variable "refresh_base_image_id" {
  type        = string
  description = "Full SIG image version resource ID to use as base for refresh builds (e.g., /subscriptions/.../galleries/.../images/.../versions/...)"
  default     = env("REFRESH_BASE_IMAGE_ID")
}

variable "refresh_base_image_version" {
  type        = string
  description = "SIG image version to use as base for refresh builds when using the same gallery (e.g., 2504.15.1). Alternative to refresh_base_image_id."
  default     = env("REFRESH_BASE_IMAGE_VERSION")
}
locals {
  # Build the full SIG image ID from gallery details + version when refresh_base_image_id is not directly provided
  refresh_base_image_id = coalesce(
    var.refresh_base_image_id,
    var.refresh_base_image_version != null && var.refresh_base_image_version != "" ? "/subscriptions/${var.sig_subscription_id}/resourceGroups/${var.sig_resource_group_name}/providers/Microsoft.Compute/galleries/${var.sig_gallery_name}/images/${local.sig_image_name}/versions/${var.refresh_base_image_version}" : null,
    "not-set"
  )

  # Validate that a base image is specified when refresh mode is enabled
  _refresh_id_valid = !local.refresh_mode || local.refresh_base_image_id != "not-set"
  _refresh_id_check = local._refresh_id_valid ? true : file("ERROR: refresh_mode is enabled but neither refresh_base_image_id nor refresh_base_image_version was provided")

  # Parse the SIG image ID into components for the shared_image_gallery source block
  # Format: /subscriptions/{sub}/resourceGroups/{rg}/providers/Microsoft.Compute/galleries/{gallery}/images/{image}/versions/{version}
  _refresh_id_parts          = local.refresh_mode ? split("/", local.refresh_base_image_id) : []
  refresh_sig_subscription   = local.refresh_mode ? local._refresh_id_parts[2] : ""
  refresh_sig_resource_group = local.refresh_mode ? local._refresh_id_parts[4] : ""
  refresh_sig_gallery_name   = local.refresh_mode ? local._refresh_id_parts[8] : ""
  refresh_sig_image_name     = local.refresh_mode ? local._refresh_id_parts[10] : ""
  refresh_sig_image_version  = local.refresh_mode ? local._refresh_id_parts[12] : ""
}

# =============================================================================
# Custom Base Image Details
# =============================================================================

# TODO: allow building from custom SIG or community gallery

variable "image_publisher" {
  type        = string
  description = "Custom base image publisher"
  default     = null
}

variable "image_offer" {
  type        = string
  description = "Custom base image offer"
  default     = null
}

variable "image_sku" {
  type        = string
  description = "Custom base image SKU"
  default     = null
}

variable "direct_shared_gallery_image_id" {
  type        = string
  description = "Direct Shared Gallery Image ID for base image"
  default     = null
}

# =============================================================================
# Image Metadata Variables
# =============================================================================

variable "image_version" {
  type        = string
  description = "Image version string (e.g., 2412.22.1)"
  default     = env("IMAGE_VERSION")
  validation {
    condition     = var.image_version == null || var.image_version == "" || can(regex("^\\d+\\.\\d+\\.\\d+$", var.image_version))
    error_message = "Image version must be in the format major.minor.patch (e.g., 2412.22.1)."
  }
}
locals {
  image_version = coalesce(var.image_version, formatdate("YYYY.MMDD.hhmmss", local.iso_format_start_time))
}

variable "retain_vm_on_fail" {
  type        = string
  description = "Retain the VM (and the resource group) if the build fails"
  default     = env("RETAIN_VM_ON_FAIL")
}
locals {
  retain_vm_on_fail = try(convert(lower(var.retain_vm_on_fail), bool), true)
}

variable "retain_vm_always" {
  type        = string
  description = "Retain the VM (and the resource group) even if an artifact-less build succeeds. Useful for manual experimentation purposes."
  default     = env("RETAIN_VM_ALWAYS")
}
locals {
  retain_vm_always = try(convert(lower(var.retain_vm_always), bool), false)
}

variable "create_vhd" {
  type        = string
  description = "Whether to export image to VHD after build"
  default     = env("CREATE_VHD")
}
locals {
  create_vhd = try(convert(lower(var.create_vhd), bool), false)
}

variable "create_image" {
  type        = string
  description = "Whether to create a SIG image version after build"
  default     = env("CREATE_IMAGE")
}

variable "is_experimental_image" {
  type        = string
  description = "1P internally-used experimental image marker for publishing to fallback catch-all SIG image definition"
  default     = env("IS_EXPERIMENTAL_IMAGE")
}
locals {
  is_experimental_image = try(convert(lower(var.is_experimental_image), bool), false)
}

locals {
  create_image          = try(convert(lower(var.create_image), bool), false)
  skip_create_artifacts = !local.create_vhd && !local.create_image
}

variable "vhd_resource_group_name" {
  type        = string
  description = "Azure resource group for the storage account holding VHD blob output"
  default     = "azhpc-images-rg"
}

variable "vhd_storage_account" {
  type        = string
  description = "Azure storage account for VHD blob output"
  default     = "azhpcstor"
}

variable "vhd_container_name" {
  type        = string
  description = "Azure storage container name for VHD blob output"
  default     = "azhpc-vhd-store"
}

# =============================================================================
# Shared Image Gallery (SIG) Variables
# =============================================================================

variable "sig_subscription_id" {
  type        = string
  description = "Subscription ID for the Shared Image Gallery (uses current subscription if empty)"
  default     = ""
}

variable "sig_resource_group_name" {
  type        = string
  description = "Resource group containing the Shared Image Gallery"
  default     = "azhpc-images-rg"
}

variable "sig_gallery_name" {
  type        = string
  description = "Name of the Shared Image Gallery"
  default     = "AzHPCImageReleaseCandidates"
}

variable "sig_image_name" {
  type        = string
  description = "Image definition name in the gallery (auto-generated if empty)"
  default     = ""
}

variable "sig_replication_regions" {
  type        = list(string)
  description = "Regions to replicate the image to (defaults to the build VM's region if not set)"
  default     = null
}
locals {
  # When enable_first_party_specifics is on and no explicit regions are provided,
  # select defaults by GPU family, with a _baremetal_1p suffix for 1P baremetal targets.
  # VR targets without a dedicated entry retain the generic region defaults.
  # Avoid gpu_sku's A100 fallback for unknown VM sizes.
  _sig_replication_key = format("%s%s",
    lookup(local.vm_size_gpu_sku_map, local.target_vm_size, ""),
    local.target_node_type == "baremetal_1p" ? "_baremetal_1p" : ""
  )

  _sig_replication_default = ["southcentralus", "northcentralus", "westcentralus", "westus", "westus2", "westus3", "eastus", "eastus2", "centralus", "centraluseuap"]
  _sig_replication_regions_map = {
    "MI300X"             = ["westus", "francecentral", "eastus2euap"]
    "NCv6"               = ["centraluseuap", "westus2", "southeastasia"]
    "GB200"              = ["centraluseuap", "eastus2euap", "northeurope", "westeurope"]
    "GB200_baremetal_1p" = ["southeastus5", "northeastus5", "centralus", "westeurope", "eastus2euap"]
    "VR200"              = ["centraluseuap", "eastus2euap", "northeurope", "westeurope","canadacentral"]
    "A100"               = concat(local._sig_replication_default, ["japaneast", "westeurope"])
  }

  first_party_sig_replication_regions = concat(
    try(local._sig_replication_regions_map[local._sig_replication_key], local._sig_replication_default),
    [local.azure_location]
  )
  sig_replication_regions = (
    var.sig_replication_regions != null
    ? var.sig_replication_regions
    : var.enable_first_party_specifics
    ? distinct(local.first_party_sig_replication_regions)
    : null
  )
}

variable "storage_account_type" {
  type        = string
  description = "Storage account type for the OS disk, managed image and gallery image version"
  default     = "Premium_LRS"
}

# =============================================================================
# Azure Linux Specific Variables
# =============================================================================

variable "azl_base_image_type" {
  type        = string
  description = "Azure Linux base image type: Marketplace-FIPS, Marketplace-Non-FIPS, 1P-FIPS, 1P-Non-FIPS (Marketplace-Non-FIPS for non-Azure Linux distros)"
  default     = env("BASE_IMAGE_VARIANT")
  validation {
    condition     = var.azl_base_image_type == null || contains(["Marketplace-FIPS", "Marketplace-Non-FIPS", "1P-FIPS", "1P-Non-FIPS", ""], var.azl_base_image_type)
    error_message = "Azure Linux base image type must be one of the following if set: Marketplace-FIPS, Marketplace-Non-FIPS, 1P-FIPS, 1P-Non-FIPS."
  }
}
locals {
  azl_base_image_type = coalesce(var.azl_base_image_type, "Marketplace-Non-FIPS")
}

# =============================================================================
# GB200 Specific Variables
# =============================================================================

variable "gb200_partuuid" {
  type        = string
  description = "Disk PartUUID for GB200 builds (required for GB200 SKU). Set to 'None' for non-GB200 builds."
  default     = env("PARTUUID")
}

# =============================================================================
# Internal Bits Variables
# =============================================================================

variable "internal_bits_container_name" {
  type        = string
  description = "Container name for internal bits (e.g., u24-gb200-internal)"
  default     = env("INTERNAL_BITS_CONTAINER_NAME")
}

variable "internal_bits_blob_name" {
  type        = string
  description = "Blob name for internal bits (e.g., u24_gb200_internal_0.0.1)"
  default     = env("INTERNAL_BITS_BLOB_NAME")
}

# =============================================================================
# Target Node Feature Variables
# =============================================================================

variable "target_node_type" {
  type        = string
  description = "Target node type: azure_vm_regular, azure_vm_akshost, baremetal_1p, baremetal_3p"
  default     = env("TARGET_NODE_TYPE")
  validation {
    condition     = var.target_node_type == null || contains(["azure_vm_regular", "azure_vm_akshost", "baremetal_1p", "baremetal_3p", ""], var.target_node_type)
    error_message = "Target_node_type must be one of: azure_vm_regular, azure_vm_akshost, baremetal_1p, baremetal_3p."
  }
}
locals {
  target_node_type = coalesce(var.target_node_type, "azure_vm_regular")
  install_script_name = local.target_node_type == "azure_vm_akshost" ? "install_aks.sh" : "install.sh"

  # Keep target-node compatibility keyed by target VM size, not GPU SKU. Multiple
  # VM sizes can map to the same GPU SKU but still represent different build targets.
  target_vm_size_allowed_node_types = {
    "Standard_ND40rs_v2"                    = ["azure_vm_regular"]
    "Standard_ND96asr_v4"                   = ["azure_vm_regular"]
    "Standard_ND96amsr_A100_v4"             = ["azure_vm_regular"]
    "Standard_ND96isr_MI300X_v5"            = ["azure_vm_regular"]
    "Standard_ND128isr_NDR_GB200_v6"        = ["azure_vm_regular", "azure_vm_akshost", "baremetal_3p"]
    "Standard_ND128isr_GB300_v6"            = ["azure_vm_regular", "azure_vm_akshost"]
    "Standard_ND168isr_VR_NVL72_v7"         = ["azure_vm_regular"]
    "Standard_NC144lds_xl_RTXPRO6000BSE_v6" = ["azure_vm_regular"]
    "ND144ISR_ETH_GB200_METAL_V6"           = ["baremetal_1p"]
    "ND144ISR_ETH_VR200_METAL_V6"           = ["baremetal_1p"]
  }
  target_vm_size_allowed_node_types_default = ["azure_vm_regular"]
  target_vm_size_node_types = lookup(local.target_vm_size_allowed_node_types, local.target_vm_size, local.target_vm_size_allowed_node_types_default)
  target_vm_size_node_type_valid = contains(local.target_vm_size_node_types, local.target_node_type)
  _target_vm_size_node_type_check = local.target_vm_size_node_type_valid ? true : file("ERROR: Unsupported TARGET_VM_SIZE/TARGET_NODE_TYPE combination. Check target_vm_size_allowed_node_types in packer/variables.pkr.hcl.")
}

locals {
  nvlink_rackscale = startswith(local.gpu_sku, "GB") || startswith(local.gpu_sku, "VR")
}

# =============================================================================
# Credentials Variables
# =============================================================================

variable "ado_access_token" {
  type        = string
  description = "Access token for ADO Internal Repos"
  default     = env("ADO_ACCESS_TOKEN")
  sensitive   = true
}

variable "baremetal_1p_login_user" {
  type        = string
  description = "First secret for baremetal_1p provisioning"
  default     = null
  sensitive   = true
}

variable "baremetal_1p_login_passwd" {
  type        = string
  description = "Second secret for baremetal_1p provisioning"
  default     = env("BAREMETAL_1P_LOGIN_PASSWD")
  sensitive   = true
}

locals {
  baremetal_1p_login_user = coalesce(var.baremetal_1p_login_user, local.ssh_username)
  _baremetal_1p_creds_valid = local.target_node_type != "baremetal_1p" || (
    var.ado_access_token != null && var.ado_access_token != "" &&
    local.baremetal_1p_login_user != null && local.baremetal_1p_login_user != "" &&
    var.baremetal_1p_login_passwd != null && var.baremetal_1p_login_passwd != ""
  )
  _baremetal_1p_creds_check = local._baremetal_1p_creds_valid ? true : file("ERROR: Baremetal 1P build requires ADO_ACCESS_TOKEN and BAREMETAL_1P_LOGIN_PASSWD environment variables")
}

# =============================================================================
# HPC Image Builder - Local Values
# =============================================================================
# Computed values and mappings for the build process
# =============================================================================

locals {
  numeric_timestamp                 = formatdate("YYYYMMDDHHmmss", local.iso_format_start_time)

  # Image naming components
  distro_version_safe = replace(local.distro_version, ".", "-")

  # Azure Linux base image type suffix (only for azurelinux)
  azl_type_suffix = local.os_family == "azurelinux" ? (
    local.azl_base_image_type == "Marketplace" ? "-mkt-fips" :
    local.azl_base_image_type == "Marketplace-Non-FIPS" ? "-mkt" :
    local.azl_base_image_type == "1P-FIPS" ? "-1p-fips" :
    local.azl_base_image_type == "1P-Non-FIPS" ? "-1p" :
    ""
  ) : ""

  architecture = (startswith(local.gpu_sku, "GB") || startswith(local.gpu_sku, "VR")) ? "aarch64" : "x86_64"
  short_uuid   = substr(replace(lower(uuidv4()), "-", ""), 0, 6)

  image_name = "${local.os_family}-${local.distro_version_safe}${local.azl_type_suffix}-${local.gpu_platform}-${local.gpu_sku}-hpc-${local.architecture}-${local.numeric_timestamp}-${local.short_uuid}"

  builtin_marketplace_base_image_details = {
    "aarch64" = {
      "Marketplace-Non-FIPS" = {
        "ubuntu" = {
          "24.04" = ["Canonical", "ubuntu-24_04-lts", "server-arm64"],
          "26.04" = ["Canonical", "ubuntu-26_04-lts", "server-arm64"]
        },
        "azurelinux" = {
          "3.0" = ["MicrosoftCBLMariner", "azure-linux-3", "azure-linux-3-kernel-hwe-arm64"]
        }
      }
    },
    "x86_64" = {
      "Marketplace-Non-FIPS" = {
        "ubuntu" = {
          "22.04" = ["Canonical", "0001-com-ubuntu-server-jammy", "22_04-lts-gen2"],
          "24.04" = ["Canonical", "ubuntu-24_04-lts", "server"],
          "26.04" = ["Canonical", "ubuntu-26_04-lts", "server"]
        },
        "alma" = {
          "8.10" = ["almalinux", "almalinux-x86_64", "8-gen2"],
          "9.9"  = ["almalinux", "almalinux-x86_64", "9-gen2"],
          "10.3"  = ["almalinux", "almalinux-x86_64", "10-gen2"]
        },
        "azurelinux" = {
          "3.0" = ["MicrosoftCBLMariner", "azure-linux-3", "azure-linux-3-gen2"]
        },
        "rocky" = {
          "8.10" = ["resf", "rockylinux-x86_64", "8-base"],
          "9.8"  = ["resf", "rockylinux-x86_64", "9-base"]
        },
        "rhel" = {
          "8.10" = ["RedHat", "RHEL", "8-lvm-gen2"],
          "9.8"  = ["RedHat", "RHEL", "9-lvm-gen2"]
        }
      },
      "Marketplace-FIPS" = {
        "azurelinux" = {
          "3.0" = ["MicrosoftCBLMariner", "azure-linux-3", "azure-linux-3-gen2-fips"]
        }
      }
    }
  }

  # these images are only accessible by 1P
  builtin_direct_shared_gallery_base_image_details = {
    "x86_64" = {
      "1P-Non-FIPS" = {
        "azurelinux" = {
          "3.0" = "/sharedGalleries/CblMariner.1P/images/azure-linux-3-gen2/versions/latest"
        }
      },
      "1P-FIPS" = {
        "azurelinux" = {
          "3.0" = "/sharedGalleries/CblMariner.1P/images/azure-linux-3-gen2-fips/versions/latest"
        }
      }
    }
  }

  # Marketplace images that require plan info (purchase agreement)
  # Plan info is { name, product, publisher } matching `az vm image show --query plan`
  builtin_marketplace_plan_info = {
    "rocky" = {
      plan_name      = local.distro_version == "8.10" ? "8-base" : "9-base"
      plan_product   = "rockylinux-x86_64"
      plan_publisher = "resf"
    }
  }
  has_plan_info = contains(keys(local.builtin_marketplace_plan_info), local.os_family) && !local.use_direct_shared_gallery_base_image && length(local.custom_base_image_detail) == 0

  use_direct_shared_gallery_base_image = local.azl_base_image_type == "1P-FIPS" || local.azl_base_image_type == "1P-Non-FIPS" || (var.direct_shared_gallery_image_id != null && var.direct_shared_gallery_image_id != "")
  custom_base_image_detail             = compact([var.image_publisher, var.image_offer, var.image_sku])
  marketplace_base_image_detail        = local.use_direct_shared_gallery_base_image ? [null, null, null] : (length(local.custom_base_image_detail) > 0 ? local.custom_base_image_detail : local.builtin_marketplace_base_image_details[local.architecture][local.azl_base_image_type][local.os_family][local.distro_version])
  image_publisher                      = local.marketplace_base_image_detail[0]
  image_offer                          = local.marketplace_base_image_detail[1]
  image_sku                            = local.marketplace_base_image_detail[2]
  direct_shared_gallery_image_id       = local.use_direct_shared_gallery_base_image ? coalesce(var.direct_shared_gallery_image_id, local.builtin_direct_shared_gallery_base_image_details[local.architecture][local.azl_base_image_type][local.os_family][local.distro_version]) : null

  # Distribution string for azhpc-images scripts
  distribution = "${local.os_family}${local.distro_version}"

  # These values are reserved for 1P internal SIG
  internal_sig_image_definition_platform = local.gpu_platform == "AMD" ? "ROCm-" : ""
  internal_sig_image_definition_sku = (
    local.gpu_sku == "V100"  ? "V100-" :
    local.gpu_sku == "GB200" && startswith(local.target_node_type, "azure_vm_") ? "GB200-" :
    local.gpu_sku == "GB200" && local.target_node_type == "baremetal_1p" ? "GB200F-" :
    local.gpu_sku == "VR200" && startswith(local.target_node_type, "azure_vm_") ? "VR200-" :
    local.gpu_sku == "VR200" && local.target_node_type == "baremetal_1p" ? "VR200F-" :
    local.gpu_sku == "NCv6"  ? "NCv6-" :
    ""
  )
  internal_sig_image_definition_details = {
    "Marketplace-Non-FIPS" = {
      "ubuntu" = {
        "22.04" = "UbuntuHPC-22.04-${local.internal_sig_image_definition_platform}${local.internal_sig_image_definition_sku}gen2",
        "24.04" = "UbuntuHPC-24.04-${local.internal_sig_image_definition_platform}${local.internal_sig_image_definition_sku}gen2",
        "26.04" = "UbuntuHPC-26.04-${local.internal_sig_image_definition_platform}${local.internal_sig_image_definition_sku}gen2"
      },
      "alma" = {
        "8.10" = "AlmaLinuxHPC-8.10-${local.internal_sig_image_definition_platform}${local.internal_sig_image_definition_sku}gen2",
        "9.9"  = "AlmaLinuxHPC-9.9-${local.internal_sig_image_definition_platform}${local.internal_sig_image_definition_sku}gen2"
        "10.3"  = "AlmaLinuxHPC-10.3-${local.internal_sig_image_definition_platform}${local.internal_sig_image_definition_sku}gen2"
      },
      "azurelinux" = {
        "3.0" = "AzureLinuxHPC-3.0-NonFIPS-${local.internal_sig_image_definition_platform}${local.internal_sig_image_definition_sku}gen2-TL"
      }
    },
    "Marketplace-FIPS" = {
      "azurelinux" = {
        "3.0" = "AzureLinuxHPC-3.0-${local.internal_sig_image_definition_platform}${local.internal_sig_image_definition_sku}gen2-TL"
      }
    },
    "1P-FIPS" = {
      "azurelinux" = {
        "3.0" = "AzureLinuxHPC-3.0-1P-${local.internal_sig_image_definition_platform}${local.internal_sig_image_definition_sku}gen2-2"
      }
    },
    "1P-Non-FIPS" = {
      "azurelinux" = {
        "3.0" = "AzureLinuxHPC-3.0-1P-NonFIPS-${local.internal_sig_image_definition_platform}${local.internal_sig_image_definition_sku}gen2-2"
      }
    }
  }
  internal_sig_image_definition = (local.skip_create_artifacts || local.is_experimental_image) ? (local.architecture == "x86_64" ? "Experimental" : "Experimental-arm64") : local.os_family == "rhel" ? var.sig_image_name : local.internal_sig_image_definition_details[local.azl_base_image_type][local.os_family][local.distro_version]
  sig_image_name                = var.sig_image_name != "" ? var.sig_image_name : local.internal_sig_image_definition
}
