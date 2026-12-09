#!/bin/bash
set -ex

source ${UTILS_DIR}/utilities.sh

gdrcopy_metadata=$(get_component_config "gdrcopy")
GDRCOPY_VERSION=$(jq -r '.version' <<< $gdrcopy_metadata)
GDRCOPY_COMMIT=$(jq -r '.commit' <<< $gdrcopy_metadata)
GDRCOPY_DISTRIBUTION=$(jq -r '.distribution' <<< $gdrcopy_metadata)

if [[ "$TARGET_NODE_TYPE" == "azure_vm_akshost" ]]; then 
    if [[ $DISTRIBUTION == *"ubuntu"* ]]; then
        # Install gdrcopy
        apt install -y build-essential devscripts debhelper check libsubunit-dev fakeroot pkg-config

        cuda_metadata=$(get_component_config "cuda")
        CUDA_DRIVER_VERSION=$(jq -r '.driver.version' <<< $cuda_metadata)


        wget https://developer.download.nvidia.com/compute/redist/gdrcopy/CUDA%20${CUDA_DRIVER_VERSION}/${GDRCOPY_DISTRIBUTION,}/${ARCHITECTURE}/gdrdrv-dkms_${GDRCOPY_VERSION}_arm64.${GDRCOPY_DISTRIBUTION}.deb
        apt install -y ./gdrdrv-dkms_${GDRCOPY_VERSION}_arm64.${GDRCOPY_DISTRIBUTION}.deb

        write_component_version "GDRCOPY" ${GDRCOPY_VERSION}
    fi
else    
    if [[ $DISTRIBUTION == "azurelinux3.0" ]]; then
        kernel_version=$(uname -r | sed 's/\-/./g')
        kernel_version=${kernel_version%.*}

        # dnf will automatically pick the correct nvidia driver version for
        # gdrcopy kmod package

        if [ "$ARCHITECTURE" = "aarch64" ]; then
            # Install gdrcopy kmod and devel packages from PMC
            dnf -y install gdrcopy \
                            gdrcopy-hwe-kmod \
                            gdrcopy-devel \
                            gdrcopy-service
            GDRCOPY_VERSION=$(sudo dnf list installed | grep -i gdrcopy.aarch64 | sed 's/.*[[:space:]]\([0-9.]*-[0-9]*\)\..*/\1/')
        else
            # V100 runs the proprietary NVIDIA driver (cuda); gdrcopy-kmod is built for
            # the open driver (cuda-open), so V100 needs the proprietary gdrdrv module.
            if [ "$SKU" = "V100" ]; then
                gdrcopy_kmod=gdrcopy-proprietary-kmod
            else
                gdrcopy_kmod=gdrcopy-kmod
            fi
            # gdrcopy_sanity and the other test tools ship per CUDA version (e.g. gdrcopy-tests-13-0).
            cuda_metadata=$(get_component_config "cuda")
            CUDA_DRIVER_VERSION=$(jq -r '.driver.version' <<< "$cuda_metadata")
            # Install gdrcopy kmod and devel packages from PMC
            dnf install -y gdrcopy \
                            "${gdrcopy_kmod}" \
                            gdrcopy-devel \
                            gdrcopy-service \
                            "gdrcopy-tests-${CUDA_DRIVER_VERSION//./-}"
            GDRCOPY_VERSION=$(sudo dnf list installed | grep -i gdrcopy.x86_64 | sed 's/.*[[:space:]]\([0-9.]*-[0-9]*\)\..*/\1/')
        fi

    else
        git clone https://github.com/NVIDIA/gdrcopy.git
        pushd gdrcopy/packages/
        git checkout ${GDRCOPY_COMMIT}
        write_repo_source_info "GDRCOPY" .. --commit "${GDRCOPY_COMMIT}"
        if [[ $DISTRIBUTION == *"ubuntu"* ]]; then
            # Install gdrcopy
            apt install -y build-essential devscripts debhelper check libsubunit-dev fakeroot pkg-config

            cuda_metadata=$(get_component_config "cuda")
            CUDA_DRIVER_VERSION=$(jq -r '.driver.version' <<< $cuda_metadata)

            CUDA=/usr/local/cuda ./build-deb-packages.sh
            apt install -y ./gdrdrv-dkms_${GDRCOPY_VERSION}_${ARCHITECTURE_DISTRO}.${GDRCOPY_DISTRIBUTION}.deb
            apt-mark hold gdrdrv-dkms
            apt install -y ./libgdrapi_${GDRCOPY_VERSION}_${ARCHITECTURE_DISTRO}.${GDRCOPY_DISTRIBUTION}.deb
            apt-mark hold libgdrapi
            apt install -y ./gdrcopy-tests_${GDRCOPY_VERSION}_${ARCHITECTURE_DISTRO}.${GDRCOPY_DISTRIBUTION}+cuda${CUDA_DRIVER_VERSION}.deb
            apt-mark hold gdrcopy-tests
            apt install -y ./gdrcopy_${GDRCOPY_VERSION}_${ARCHITECTURE_DISTRO}.${GDRCOPY_DISTRIBUTION}.deb
            apt-mark hold gdrcopy
        elif [[ $DISTRIBUTION == almalinux* ]] || [[ $DISTRIBUTION == rocky* ]] || [[ $DISTRIBUTION == rhel* ]]; then
            nvidia_metadata=$(get_component_config "nvidia")
            nvidia_driver_metadata=$(jq -r '.driver' <<< $nvidia_metadata)
            NVIDIA_DRIVER_VERSION=$(jq -r '.version' <<< $nvidia_driver_metadata)

            CUDA=/usr/local/cuda ./build-rpm-packages.sh -m
            # gdrcopy-kmod recommends kmod-nvidia-latest-dkms, which would replace the runfile driver's kernel module.
            dnf install -y --nogpgcheck --setopt=install_weak_deps=False \
                "./gdrcopy-kmod-${GDRCOPY_VERSION}dkms.${GDRCOPY_DISTRIBUTION}.noarch.rpm" \
                "./gdrcopy-${GDRCOPY_VERSION}.${GDRCOPY_DISTRIBUTION}.x86_64.rpm" \
                "./gdrcopy-devel-${GDRCOPY_VERSION}.${GDRCOPY_DISTRIBUTION}.noarch.rpm" \
                "./gdrcopy-kmod-$(uname -r)-nvidia-${NVIDIA_DRIVER_VERSION}-${GDRCOPY_VERSION}.${GDRCOPY_DISTRIBUTION}.x86_64.rpm"
            dnf_pin_packages "gdrcopy*"
        fi
        popd
    fi
fi    
write_component_version "GDRCOPY" ${GDRCOPY_VERSION}
