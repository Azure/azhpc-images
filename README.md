[![Build Status](https://dev.azure.com/hpc-platform-team/hpc-image-val/_apis/build/status/hpc-image-build?branchName=master)](https://dev.azure.com/hpc-platform-team/hpc-image-val/_build/latest?definitionId=3&branchName=master)

|OS Version|Status Badge|
|----------|------------|
|Ubuntu 22.04|[![Build Status](https://dev.azure.com/hpc-platform-team/hpc-image-val/_apis/build/status/hpc-image-build?branchName=master&jobName=Validate_Virtual_Machine&configuration=Validate_Virtual_Machine%20ubuntu_22.04)](https://dev.azure.com/hpc-platform-team/hpc-image-val/_build/latest?definitionId=3&branchName=master)
|Ubuntu 24.04|[![Build Status](https://dev.azure.com/hpc-platform-team/hpc-image-val/_apis/build/status/hpc-image-build?branchName=master&jobName=Validate_Virtual_Machine&configuration=Validate_Virtual_Machine%20ubuntu_24.04)](https://dev.azure.com/hpc-platform-team/hpc-image-val/_build/latest?definitionId=3&branchName=master)
|AlmaLinux 8.10|[![Build Status](https://dev.azure.com/hpc-platform-team/hpc-image-val/_apis/build/status/hpc-image-build?branchName=master&jobName=Validate_Virtual_Machine&configuration=Validate_Virtual_Machine%20alma8.10)](https://dev.azure.com/hpc-platform-team/hpc-image-val/_build/latest?definitionId=3&branchName=master)
|AlmaLinux 9.7|[![Build Status](https://dev.azure.com/hpc-platform-team/hpc-image-val/_apis/build/status/hpc-image-build?branchName=master&jobName=Validate_Virtual_Machine&configuration=Validate_Virtual_Machine%20alma9.7)](https://dev.azure.com/hpc-platform-team/hpc-image-val/_build/latest?definitionId=3&branchName=master)
|Rocky Linux 8.10|Build pipeline pending
|Rocky Linux 9.7|Build pipeline pending
|Azure Linux 3.0|[![Build Status](https://dev.azure.com/hpc-platform-team/hpc-image-val/_apis/build/status/hpc-image-build?branchName=master&jobName=Validate_Virtual_Machine&configuration=Validate_Virtual_Machine%20azurelinux3.0)](https://dev.azure.com/hpc-platform-team/hpc-image-val/_build/latest?definitionId=3&branchName=master)

# Azure HPC/AI VM Images

This repository houses a collection of scripts meticulously crafted for installing High-Performance Computing (HPC) and Artificial Intelligence (AI) libraries, along with tools essential for building Azure HPC/AI images. Whether you're provisioning compute-intensive workloads or crafting advanced AI models in the cloud, these scripts streamline the process, ensuring efficiency and reliability in your deployments.

Following are the current supported HPC/AI VM images that are available in Azure Marketplace:
- [Ubuntu-HPC](https://azuremarketplace.microsoft.com/en-us/marketplace/apps/microsoft-dsvm.ubuntu-hpc) 22.04 (microsoft-dsvm:ubuntu-hpc:2204:latest)
- [Ubuntu-HPC](https://azuremarketplace.microsoft.com/en-us/marketplace/apps/microsoft-dsvm.ubuntu-hpc) 22.04 V100 (microsoft-dsvm:ubuntu-hpc:2204-v100:latest)
- [Ubuntu-HPC](https://azuremarketplace.microsoft.com/en-us/marketplace/apps/microsoft-dsvm.ubuntu-hpc) 22.04 ROCm (microsoft-dsvm:ubuntu-hpc:2204-rocm:latest)
- [Ubuntu-HPC](https://azuremarketplace.microsoft.com/en-us/marketplace/apps/microsoft-dsvm.ubuntu-hpc) 24.04 (microsoft-dsvm:ubuntu-hpc:2404:latest)
- [Ubuntu-HPC](https://azuremarketplace.microsoft.com/en-us/marketplace/apps/microsoft-dsvm.ubuntu-hpc) 24.04 ROCm (microsoft-dsvm:ubuntu-hpc:2404-rocm:latest)
- [AlmaLinux-HPC](https://azuremarketplace.microsoft.com/en-us/marketplace/apps/almalinux.almalinux-hpc) 8.10 (almalinux:almalinux-hpc:8_10-hpc-gen2:latest)
- [AlmaLinux-HPC](https://azuremarketplace.microsoft.com/en-us/marketplace/apps/almalinux.almalinux-hpc) 8.10 V100 (almalinux:almalinux-hpc:8_10-hpc-v100-gen2:latest)
- [AlmaLinux-HPC](https://azuremarketplace.microsoft.com/en-us/marketplace/apps/almalinux.almalinux-hpc) 9.7 (almalinux:almalinux-hpc:9-hpc-gen2:latest)
- Rocky Linux 8.10 HPC (scripts available, marketplace publication pending)
- Rocky Linux 9.7 HPC (scripts available, marketplace publication pending)
- [AzureLinux-HPC]() 3 (azure-hpc:azurelinux-hpc:3:latest)
- [AzureLinux-HPC]() 3-FIPS (azure-hpc:azurelinux-hpc:3-fips:latest)
- [AzureLinux-HPC]() 3-V100 (azure-hpc:azurelinux-hpc:3-v100:latest)
- [AzureLinux-HPC]() 3-V100-FIPS (azure-hpc:azurelinux-hpc:3-v100-fips:latest)  

# How to Use

This repo uses [Azure CLI](https://learn.microsoft.com/en-us/cli/azure/?view=azure-cli-latest) and [Packer](https://developer.hashicorp.com/packer/integrations/hashicorp/azure/latest/components/builder/arm) to build images. (Note: only WSL/Linux is supported at the moment)
By default, Packer will only run the image building scripts on the build VM, then deprovision and clean up the resources if everything succeeds. Your local public keys are automatically copied to the build VM to facilitate SSH-based troubleshooting if Packer fails. Default username is `hpcuser`. Set `retain_vm_always` to true if you'd like to skip deprovisioning/resource deletion (for e.g. manual inspection of VM).
For a quick dry-run-like test run, set `skip_hpc` to true.
See the Packer files for details of variables (e.g. variables specifying which SIG gallery to publish images to).

```bash
# Sign in Azure CLI
az login
# Initialize Packer with Azure plugin
cd packer
packer init .
packer build --var 'target_vm_size=Standard_ND96asr_v4' --var 'os_family=ubuntu' --var 'distro_version=24.04' --var 'azure_location=southcentralus' --on-error=run-cleanup-provisioner .
```

# Kernel Update/Patching

## Selecting a kernel source

Ubuntu 22.04, 24.04, and 26.04 builds use the following source selection:

| Kernel source | `use_ubuntu_ppa_repo` | `use_ubuntu_proposed_suite` |
| --- | --- | --- |
| Default Ubuntu archive | `false` | `false` |
| Ubuntu proposed | `false` | `true` |
| Launchpad PPA | `true` | Either value |

PPA selection takes precedence when both options are enabled. PPA builds also require:

- `ubuntu_ppa_repo_name`: the repository in `ppa:<owner>/<name>` format.
- `ubuntu_ppa_kernel_patch_version`: the exact version of the kernel **meta-package** in that PPA, rather than the kernel release reported by `uname -r`.

PPA and proposed repositories are kept at low APT priority for subsequent upgrades. This allows the build to install the selected kernel without making those repositories the default source for other package upgrades.

## 64K kernels for NVLink rackscale

Ubuntu 24.04 NVLink rackscale builds with `kernel_version=7.0` select `linux-azure-64k`, regardless of whether the source is the Ubuntu archive, proposed, or a PPA. The build removes the corresponding 4K Azure kernel packages and retains the 64K packages and shared headers.

After booting the built image, verify the page size:

```bash
getconf PAGE_SIZE
# Expected: 65536
```

## Kernel updates after deployment

Historically, OS kernel updates broke compatibility of HPC components we install (e.g., Lustre), so the kernel was excluded from updates. Lustre was the last component tightly coupled to a specific kernel version, and it has since been switched to DKMS. As a result, the kernel is **no longer locked by default** in our HPC images, and kernel updates are now allowed.

Ubuntu images, including AMD and AKS host images, configure the CUDA APT repository and install its latest DKMS package through [install_cuda_repo_and_dkms.sh](components/install_cuda_repo_and_dkms.sh) before installing kernel modules. A DKMS-specific APT preference favors NVIDIA's more up-to-date prebuilt package. On AMD images, all other packages from the CUDA repository are blocked by an APT pin; NVIDIA images retain the CUDA keyring's normal repository preferences. RHEL-family DKMS installation is unchanged.

If you prefer to keep the kernel from updating (e.g., to avoid a kernel update potentially breaking your environment), you can lock it yourself on the running VM:

- **AlmaLinux / Rocky Linux (dnf):**
  ```bash
    echo "exclude=kernel*" | tee -a /etc/dnf/dnf.conf
    # Disable dependencies on kernel core
    sed -i "$ s/$/ shim*/" /etc/dnf/dnf.conf
    sed -i "$ s/$/ grub2*/" /etc/dnf/dnf.conf
  ```
- **Ubuntu (apt):**
  ```bash
  # Hold the Azure kernel meta-package (adjust the name to your installed kernel, e.g. linux-azure, linux-azure-6.8, linux-azure-lts-22.04, linux-azure-nvidia)
  sudo apt-mark hold linux-azure linux-image-azure
  ```
- **Azure Linux (tdnf/dnf):**
  ```bash
    # Disable kernel updates
    echo "exclude=kernel* kmod*" | tee -a /etc/dnf/dnf.conf
    # Since tdnf is the default package manager and
    # because /etc/tdnf/tdnf.conf does not recongnize
    # exclude option adding a kernel package lock file
    # https://github.com/vmware/tdnf/wiki/Configuration-Options#package-locks
    mkdir -p /etc/tdnf/locks.d
    echo kernel > /etc/tdnf/locks.d/kernel.conf # wild cards don't seem  to work
    echo kernel-headers >> /etc/tdnf/locks.d/kernel.conf
    echo kmod >> /etc/tdnf/locks.d/kernel.conf
  ```

Our HPC image releasing primary cadence is quarterly. In between releases, if we get flagged for security issues, we quickly apply the patch and release a hotfix in an adhoc fashion which can be done within a week or two.

Please keep using our latest HPC images. If any compliance issues (e.g., security bugs) are identified, please also report them (and patches, if any) to us. We will apply the fix and release the patched images as a hotfix.

# Collecting Diagnostics

If you run into a problem with a VM built from our HPC/AI images, run the bundled diagnostics script and attach the output to your support request. It collects system, hardware (`lspci`, `dmidecode`, `lsmod`, `dmesg`), network/InfiniBand, GPU, MPI/NCCL and image information from the VM into a single tarball. On NVIDIA VMs the bundle includes a full report from NVIDIA's `nvidia-bug-report.sh`.

```bash
sudo azhpc-diagnostics
```

The script needs root and exits with an error if it isn't run as root (for example, with `sudo`).

The script is installed at `/opt/azurehpc/diagnostics/azhpc-diagnostics.sh` (`azhpc-diagnostics` is a link to it in `/usr/sbin`). When it finishes, it prints a short list of automatically detected issues and the path of the bundle. The checks compare the hardware visible on the VM with the hardware its VM size should have (taken from the Azure Instance Metadata Service). They report, for example, missing GPUs or InfiniBand devices, GPU drivers that aren't loaded, GPU Xid/ECC errors, inactive InfiniBand ports, a stopped NVIDIA Fabric Manager, DKMS modules that aren't built for the running kernel, and an image built for another GPU vendor than the VM has.

```
Diagnostics bundle: /var/tmp/azhpc-diagnostics-<hostname>-<timestamp>.tar.gz
```

By default the script only runs read-only commands, so it is safe to run while workloads are running. It usually takes a few minutes on GPU VMs, mostly due to `nvidia-bug-report.sh`.

|Option|Description|
|------|-----------|
|`-o`, `--output-dir DIR`|Directory to write the tarball to (default: `/var/tmp`)|
|`--gpu-diag LEVEL`|Also run `dcgmi diag -r LEVEL` (1-3) on NVIDIA GPUs. Stresses the GPUs; do not run alongside workloads|
|`--nhc`|Also run the [Azure HPC node health checks](https://github.com/Azure/azurehpc-health-checks). Stresses GPUs and network; do not run alongside workloads|
|`--no-bug-report`|Skip `nvidia-bug-report.sh` (for example, if it hangs)|
|`--timeout SECONDS`|Per-command timeout (default: 120)|
|`-h`, `--help`|Show all options|

For example, to also run a quick GPU diagnostic on an idle NVIDIA VM:

```bash
sudo azhpc-diagnostics --gpu-diag 1
```

Nothing is uploaded by the script; the bundle stays on the VM and is only readable by root. It may contain hostnames, IP/MAC addresses and hardware serial numbers, so review it before sharing.

Besides the raw command output, the bundle contains `facts.json`, a structured summary of the collected data, and `findings.json`/`findings.txt`, the result of the automated checks. Neither is produced by running commands on the VM: `azhpc-diagnostics-facts.py` builds `facts.json` from the collected files, and the checks only read `facts.json`. The checks can be re-run on an extracted bundle on any machine with Python 3:

```bash
python3 /opt/azurehpc/diagnostics/azhpc-diagnostics-analyze.py <extracted bundle directory>
```

The image build collects part of its build evidence with the same code (only the parts that don't need GPUs or InfiniBand, since images can be built on general-purpose VMs), and records what the image was built for in `/opt/azurehpc/diagnostics/build-manifest.json`.

# Contributing

This project welcomes contributions and suggestions.  Most contributions require you to agree to a
Contributor License Agreement (CLA) declaring that you have the right to, and actually do, grant us
the rights to use your contribution. For details, visit https://cla.opensource.microsoft.com.

When you submit a pull request, a CLA bot will automatically determine whether you need to provide
a CLA and decorate the PR appropriately (e.g., status check, comment). Simply follow the instructions
provided by the bot. You will only need to do this once across all repos using our CLA.

This project has adopted the [Microsoft Open Source Code of Conduct](https://opensource.microsoft.com/codeofconduct/).
For more information see the [Code of Conduct FAQ](https://opensource.microsoft.com/codeofconduct/faq/) or
contact [opencode@microsoft.com](mailto:opencode@microsoft.com) with any additional questions or comments.
