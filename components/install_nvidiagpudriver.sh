#!/bin/bash
set -ex

source ${UTILS_DIR}/utilities.sh

# Install NVIDIA driver
nvidia_metadata=$(get_component_config "nvidia")
cuda_metadata=$(get_component_config "cuda")

if [[ $DISTRIBUTION == "azurelinux3.0" ]]; then
    if [ "$SKU" = "V100" ]; then
        # V100 requires proprietary kernel modules
        AL3_GPU_DRIVER_PACKAGES="cuda"
    elif [ "$ARCHITECTURE" = "aarch64" ]; then
        AL3_GPU_DRIVER_PACKAGES="cuda-open-hwe"
    else
        AL3_GPU_DRIVER_PACKAGES="cuda-open"
    fi

    if [[ "$ARCHITECTURE" == "aarch64" ]]; then
        curl https://packages.microsoft.com/azurelinux/3.0/prod/nvidia/aarch64/config.repo > /etc/yum.repos.d/azurelinux-nvidia-prod.repo
        curl https://developer.download.nvidia.com/compute/cuda/repos/azl3/sbsa/cuda-azl3.repo > /etc/yum.repos.d/cuda-azl3.repo
    else
        curl https://packages.microsoft.com/azurelinux/3.0/prod/nvidia/x86_64/config.repo > /etc/yum.repos.d/azurelinux-nvidia-prod.repo
        curl https://developer.download.nvidia.com/compute/cuda/repos/azl3/x86_64/cuda-azl3.repo > /etc/yum.repos.d/cuda-azl3.repo
    fi

    # Prefer PMC (default priority 99) for overlaps, even if NVIDIA has a newer version.
    # Keep NVIDIA's repo available for packages only it provides, such as the CUDA toolkit.
    dnf config-manager --save --setopt='cuda-azl3*.priority=200' >/dev/null

    # Disable the NVIDIA CUDA repo during driver install -- all driver
    # packages come from PMC and the CUDA repo has an identically-named
    # 'cuda' meta-package that would conflict.
    AL3_GPU_DRIVER_VERSION=$(jq -r '.driver.version // empty' <<< "$nvidia_metadata")
    dnf install -y --disablerepo='cuda-azl3*' "${AL3_GPU_DRIVER_PACKAGES}${AL3_GPU_DRIVER_VERSION:+-$AL3_GPU_DRIVER_VERSION}"
    NVIDIA_DRIVER_VERSION=$(dnf list installed | grep "^${AL3_GPU_DRIVER_PACKAGES}\." | sed 's/.*\s\+\([0-9.]\+-[0-9]\+\)_.*/\1/')

    # Keep later DNF operations from moving the PMC-installed driver family.
    dnf_pin_packages "${AL3_GPU_DRIVER_PACKAGES}"
elif [[ $DISTRIBUTION == *"ubuntu"* ]]; then
    # APT-based NVIDIA driver installation for Ubuntu
    NVIDIA_DRIVER_VERSION=$(jq -r '.driver.version' <<< $nvidia_metadata)
    apt install -y "nvidia-driver-pinning-${NVIDIA_DRIVER_VERSION}"
    if [[ "$DISTRIBUTION" == "ubuntu26.04" && "$SKU" == "VR200" ]]; then
        # Use the headless driver for GPU compute without desktop graphics dependencies.
        nvidia_dkms_package=nvidia-dkms-open
        driver_packages=("$nvidia_dkms_package" nvidia-headless-open nvidia-modprobe nvidia-persistenced)
    else
        driver_branch=${NVIDIA_DRIVER_VERSION#*:}
        driver_branch=${driver_branch%%[.-]*}
        if [[ ! "$driver_branch" =~ ^[1-9][0-9]*$ ]]; then
            echo "ERROR: Cannot determine the NVIDIA driver branch from '${NVIDIA_DRIVER_VERSION}'." >&2
            exit 1
        fi
        # NVIDIA removed the branch number from Ubuntu package names in R590.
        branch_suffix=
        if (( driver_branch < 590 )); then
            branch_suffix="-$driver_branch"
        fi
        nvidia_dkms_package="nvidia-dkms${branch_suffix}"

        if [[ "$SKU" == "V100" ]]; then
            # V100 requires proprietary kernel modules
            driver_packages=(cuda-drivers)
        else
            nvidia_dkms_package+="-open"
            if [[ "${NVLINK_RACKSCALE,,}" == "true" ]]; then
                driver_packages=("nvidia-driver${branch_suffix}-open" "$nvidia_dkms_package" nvidia-modprobe)
            else
                driver_packages=(nvidia-open)
            fi
        fi
    fi
    apt install -y "${driver_packages[@]}"


    installed_driver_version=$(dpkg-query -W -f='${Version}' "$nvidia_dkms_package")
    installed_driver_version=${installed_driver_version#*:}
    installed_driver_version=${installed_driver_version%-*}
    if [[ $NVIDIA_DRIVER_VERSION =~ ^[0-9]+$ && $installed_driver_version != "$NVIDIA_DRIVER_VERSION".* ]]; then
        echo "ERROR: ${nvidia_dkms_package} version '${installed_driver_version}' does not match pinned branch ${NVIDIA_DRIVER_VERSION}." >&2
        exit 1
    fi
    NVIDIA_DRIVER_VERSION=$installed_driver_version

    # Remove unused configuration file if created by the NVIDIA driver package
    rm -f /etc/modprobe.d/nvidia-graphics-drivers-kms.conf

    # The VR200 recipe keeps profiling restricted to administrators by default.
    if [[ "$SKU" != "VR200" ]]; then
        echo 'options nvidia NVreg_RestrictProfilingToAdminUsers=0' | tee /etc/modprobe.d/nvprofiling.conf
    fi

    # nvidia-peermem is NOT modprobe'd at build time. Loading it before the
    # first reboot is fragile across the matrix of distros / kernels we
    # support (e.g. Ubuntu 26.04 needs DOCA-OFED's patched ib_core in
    # /lib/modules/$(uname -r)/updates/dkms/ which is not active in the
    # build kernel; general-purpose build SKUs have no IB hardware to load
    # against; baremetal builds reboot before IB is fully up). The module is
    # queued for first boot via /etc/modules-load.d/nvidia-peermem.conf
    # written below and via the openibd ExecStartPost drop-in installed by
    # setup_sku_customizations.sh.
else
    # RHEL-family: AlmaLinux, Rocky Linux, RHEL - .run file installation
    NVIDIA_DRIVER_VERSION=$(jq -r '.driver.version' <<< $nvidia_metadata)
    NVIDIA_DRIVER_SHA256=$(jq -r '.driver.sha256' <<< $nvidia_metadata)
    NVIDIA_DRIVER_URL=https://us.download.nvidia.com/tesla/${NVIDIA_DRIVER_VERSION}/NVIDIA-Linux-x86_64-${NVIDIA_DRIVER_VERSION}.run
    CUDA_DRIVER_DISTRIBUTION=$(jq -r '.driver.distribution' <<< $cuda_metadata)

    if [ "$SKU" = "V100" ]; then
        KERNEL_MODULE_TYPE="proprietary"
    else
        KERNEL_MODULE_TYPE="open"
    fi

    download_and_verify $NVIDIA_DRIVER_URL ${NVIDIA_DRIVER_SHA256}
    bash NVIDIA-Linux-x86_64-${NVIDIA_DRIVER_VERSION}.run --silent --dkms --kernel-module-type=${KERNEL_MODULE_TYPE}
    if [[ $DISTRIBUTION == almalinux* ]] || [[ $DISTRIBUTION == rocky* ]] || [[ $DISTRIBUTION == rhel* ]]; then
        dkms install --no-depmod -m nvidia -v ${NVIDIA_DRIVER_VERSION} -k `uname -r` --force
    fi
    # nvidia-peermem is NOT modprobe'd at build time -- see comment in the
    # Ubuntu branch above. The module is queued for first boot via
    # /etc/modules-load.d/nvidia-peermem.conf written below and via the
    # openibd ExecStartPost drop-in installed by setup_sku_customizations.sh.
fi
write_component_version "NVIDIA" ${NVIDIA_DRIVER_VERSION}

touch /etc/modules-load.d/nvidia-peermem.conf
echo "nvidia_peermem" >> /etc/modules-load.d/nvidia-peermem.conf


if [[ "${TARGET_NODE_TYPE:-azure_vm_regular}" == "baremetal_1p" || "${TARGET_NODE_TYPE:-azure_vm_regular}" == "baremetal_3p" ]]; then
    echo "options nvidia NVreg_GrdmaPciTopoCheckOverride=1" >> /etc/modprobe.d/nvidia.conf
fi

if [[ "$TARGET_NODE_TYPE" != "azure_vm_akshost" ]]; then
    # Install CUDA toolkit
    CUDA_DRIVER_VERSION=$(jq -r '.driver.version' <<< $cuda_metadata)
    CUDA_SAMPLES_VERSION=$(jq -r '.samples.version' <<< $cuda_metadata)
    CUDA_SAMPLES_SHA256=$(jq -r '.samples.sha256' <<< $cuda_metadata)

    if [[ $DISTRIBUTION == *"ubuntu"* ]]; then
        CUDA_TOOLKIT_PACKAGE_VERSION=$(jq -r '.driver.package_version // empty' <<< $cuda_metadata)
        if [[ "$DISTRIBUTION" == "ubuntu26.04" && "$SKU" == "VR200" ]]; then
            apt install -y "cuda-toolkit-${CUDA_DRIVER_VERSION//./-}=${CUDA_TOOLKIT_PACKAGE_VERSION}"
        else
            apt install -y cuda-toolkit-${CUDA_DRIVER_VERSION//./-}
        fi
    elif [[ $DISTRIBUTION == "azurelinux3.0" ]]; then    
        dnf install -y cuda-toolkit-${CUDA_DRIVER_VERSION//./-}
    else
        # RHEL-family: AlmaLinux, Rocky Linux, RHEL, etc.
        dnf config-manager --add-repo https://developer.download.nvidia.com/compute/cuda/repos/${CUDA_DRIVER_DISTRIBUTION}/x86_64/cuda-${CUDA_DRIVER_DISTRIBUTION}.repo

        # DOCA ships mft tied to the kernel-mft-dkms it built; cuda-rhel9
        # ships mft on a different cadence (sometimes newer). Letting
        # cuda-rhel9 offer mft causes 'dnf check-update' to flag a
        # stale-package upgrade in verify_package_updates and risks an
        # accidental upgrade that breaks compat with the DOCA-built
        # kernel-mft-dkms. mft must track DOCA, not CUDA. Same pattern as
        # install_nvidia_fabric_manager.sh excluding nvidia-fabricmanager*
        # from cuda-azl3 on AzureLinux 3, and a per-repo replacement for
        # the (removed) global DOCA pin in install_doca.sh.
        cuda_excludes="mft* kernel-mft*"
        # CUDA 13 cccl packages obsolete cuda-cccl-12-*, which is still required
        # by cuda-cudart-devel-12-* and makes later DNF transactions unsolvable.
        if [[ "${CUDA_DRIVER_VERSION}" == 12.* ]]; then
            cuda_excludes="${cuda_excludes} cccl-*"
            if [[ $DISTRIBUTION == rhel* ]]; then
                rhel_version=${DISTRIBUTION#rhel}
                dnf config-manager --save \
                    --setopt="rhel-${rhel_version%%.*}-for-${ARCHITECTURE}-supplementary-rhui-rpms.excludepkgs=cccl-*" >/dev/null
            fi
        fi

        dnf config-manager --save \
            --setopt="cuda-${CUDA_DRIVER_DISTRIBUTION}-x86_64.excludepkgs=${cuda_excludes}" >/dev/null

        dnf clean expire-cache
        dnf install -y cuda-toolkit-${CUDA_DRIVER_VERSION//./-}
    fi

    echo 'export CUDA_HOME=/usr/local/cuda' | tee /etc/profile.d/cuda.sh > /dev/null
    echo 'export PATH="$CUDA_HOME/bin${PATH:+:$PATH}"' | tee -a /etc/profile.d/cuda.sh > /dev/null
    echo 'export LD_LIBRARY_PATH="$CUDA_HOME/lib64${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"' | tee -a /etc/profile.d/cuda.sh > /dev/null

    # Ensure proper permissions
    chmod 644 /etc/profile.d/cuda.sh

    cuda_version=$(source /etc/profile; nvcc --version | grep release | awk '{print $6}' | cut -c2-)
    write_component_version "CUDA" ${cuda_version}

    $COMPONENT_DIR/install_cuda_samples.sh

fi

$COMPONENT_DIR/install_gdrcopy.sh

if [[ "${NVLINK_RACKSCALE,,}" != "true" ]]; then
    # Install nvidia fabric manager (required for ND96asr_v4)
    $COMPONENT_DIR/install_nvidia_fabric_manager.sh
else
    # The VR200 recipe keeps profiling restricted to administrators by default.
    if [[ "$SKU" != "VR200" ]]; then
        echo 'options nvidia NVreg_RestrictProfilingToAdminUsers=0' | tee /etc/modprobe.d/nvprofiling.conf
    fi

    # Enable CDMM mode
    echo 'options nvidia NVreg_CoherentGPUMemoryMode=driver' | tee /etc/modprobe.d/nvidia-openrm.conf
    
    # Install NVIDIA IMEX
    nvidia_imex_metadata=$(jq -r '.imex' <<< $nvidia_metadata)
    IMEX_VERSION=$(jq -r '.version' <<< $nvidia_imex_metadata)

    if [[ $DISTRIBUTION == "azurelinux3.0" ]]; then
        DRIVER_MAJOR=${NVIDIA_DRIVER_VERSION%%.*}
        if [[ "$DRIVER_MAJOR" =~ ^[0-9]+$ ]] && (( DRIVER_MAJOR >= 620 )); then
            dnf install -y "nvidia-imex-direct-${IMEX_VERSION}"
        else
            dnf install -y "nvidia-imex-${IMEX_VERSION}"
        fi
    elif [[ $DISTRIBUTION == *"ubuntu"* ]]; then
        if [[ "$DISTRIBUTION" == "ubuntu26.04" && "$SKU" == "VR200" ]]; then
            # The NVIDIA driver pin selects the matching IMEX compatibility library.
            apt-get install -y libnvidia-imex1 "nvidia-imex-direct=${IMEX_VERSION}"
        else
            apt-get install nvidia-imex -y
        fi
    else
        echo "Unsupported distribution for nvidia-imex: $DISTRIBUTION"
        exit 1
    fi

    write_component_version "IMEX" $IMEX_VERSION

    # Add configuration to /etc/modprobe.d/nvidia.conf
    cat <<EOF >> /etc/modprobe.d/nvidia.conf
options nvidia NVreg_CreateImexChannel0=1
EOF

    if [[ $DISTRIBUTION == "azurelinux3.0" ]]; then
        dracut --force
    else #ubuntu
        sudo update-initramfs -u -k all
    fi

    # Configuring nvidia-imex service
    systemctl enable nvidia-imex.service

fi

$COMPONENT_DIR/configure_nvidia_persistence.sh

# cleanup downloaded files
rm -rf *.run *.tar.gz *.rpm
(
    shopt -s dotglob nullglob
    rm -rf -- */ || true
)
