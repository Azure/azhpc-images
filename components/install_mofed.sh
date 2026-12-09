#!/bin/bash
set -ex

source ${UTILS_DIR}/utilities.sh

# NVIDIA's doca-sosreport (sos with NVIDIA plugins), which Ubuntu gets from doca-ofed. The doca-host
# package is a local repo with the full DOCA stack: install only doca-sosreport from it, then remove it
# so later dnf runs can't replace Azure Linux's rdma-core, UCX, or kernel modules. The rest of the NVIDIA
# userspace Ubuntu gets is left out:
# - MFT (mft, mft-mlx5, mft-nvredfish): its bundled /etc/mft/ca-bundle.crt still trusts the eMudhra
#   (emSign) and AAA Certificate Services roots that Azure Linux distrusts (microsoft/azurelinux#20122).
#   Azure Linux's patched mstflint provides the open-source firmware tools instead.
# - ibutils2 and OpenSM: a VM's InfiniBand VF has no fabric-management access, so ibdiagnet can't
#   discover the fabric and OpenSM can't run as a subnet manager. DOCA's opensm, opensm-libs and
#   opensm-devel would also replace Azure Linux's packages of the same names.
install_doca_userspace_tools() {
    local doca_metadata doca_version doca_url doca_sha256 doca_file doca_nevras
    local doca_pkgs=(doca-sosreport)

    doca_metadata=$(get_component_config "doca")
    doca_version=$(jq -r '.version' <<< "${doca_metadata}")
    # doca-sosreport only ships from DOCA 3.3.0 on (Ubuntu's doca-ofed pulls it in from then), so
    # x86_64's DOCA 3.2.3 has none and nothing needs to be downloaded.
    if [[ "$(printf '%s\n' 3.3.0 "${doca_version}" | sort -V | head -n1)" != "3.3.0" ]]; then
        echo "DOCA ${doca_version} ships no doca-sosreport; nothing to install from DOCA"
        return 0
    fi
    doca_url=$(jq -r '.url' <<< "${doca_metadata}")
    doca_sha256=$(jq -r '.sha256' <<< "${doca_metadata}")
    download_and_verify "${doca_url}" "${doca_sha256}"
    doca_file=$(realpath "$(basename "${doca_url}")")

    # Verified by sha256 above.
    dnf install -y --nogpgcheck "${doca_file}"
    # dnf only considers a package from the highest-priority repo that has it, such as a build
    # pipeline's priority=1 repo. Name DOCA's exact builds so no other repo's package can match.
    mapfile -t doca_nevras < <(dnf -q --repo=doca repoquery --latest-limit=1 \
        --qf '%{name}-%{evr}.%{arch}' "${doca_pkgs[@]}")
    if [[ ${#doca_nevras[@]} -ne ${#doca_pkgs[@]} ]]; then
        echo "ERROR: need one DOCA build each of ${doca_pkgs[*]}; found: ${doca_nevras[*]:-none}" >&2
        exit 1
    fi
    dnf install -y --setopt=doca.gpgcheck=1 \
        --setopt=doca.includepkgs="$(IFS=,; echo "${doca_pkgs[*]}")" \
        "${doca_nevras[@]}"
    dnf remove -y doca-host
    # doca-host doesn't own these directories, so removing it leaves them behind empty.
    find /usr/share -maxdepth 2 -type d -empty \( -path '/usr/share/doca-host-*' -o -path /usr/share/doc/doca \) -delete
    rm -f "${doca_file}"
}

if [[ $DISTRIBUTION == "azurelinux3.0" ]]; then
    # Packages for MOFED
    dnf install -y iptables-devel \
        libdb-devel \
        libmnl-devel \
        libgudev \
        fuse-devel \
        libgudev-devel \
        pciutils-devel \
        libusb \
        openssl-devel \
        libusb-devel \
        flex \
        lsof \
        automake \
        autoconf
    
    if [ "$ARCHITECTURE" = "aarch64" ]; then
        dnf install -y mlnx-ofa_kernel \
                    mlnx-ofa_kernel-hwe-modules \
                    mlnx-ofa_kernel-hwe-devel \
                    mlnx-ofa_kernel-source \
                    mft_kernel-hwe \
                    iser-hwe \
                    isert-hwe \
                    mlnx-nfsrdma-hwe \
                    srp-hwe \
                    xpmem \
                    xpmem-hwe-modules
    else
        # KNEM is x86_64-only: arm64 follows DOCA 3.5.0, which no longer ships it.
        dnf install -y mlnx-ofa_kernel \
                    mlnx-ofa_kernel-modules \
                    mlnx-ofa_kernel-devel \
                    mlnx-ofa_kernel-source \
                    mft_kernel \
                    iser \
                    isert \
                    knem \
                    knem-modules \
                    ucx-knem \
                    mlnx-nfsrdma \
                    srp \
                    xpmem \
                    xpmem-modules
    fi     


    dnf install -y libibumad \
                    infiniband-diags \
                    libibverbs \
                    libibverbs-utils \
                    ofed-scripts \
                    mlnx-tools \
                    librdmacm \
                    librdmacm-utils \
                    rdma-core \
                    rdma-core-devel \
                    mstflint \
                    ibacm \
                    ibarr \
                    ibsim \
                    perftest \
                    libxpmem \
                    libxpmem-devel \
                    mlnx-ethtool \
                    mlnx-iproute2 \
                    multiperf \
                    srp_daemon \
                    ucx \
                    ucx-cma \
                    ucx-devel \
                    ucx-ib \
                    ucx-ib-mlx5 \
                    ucx-rdmacm \
                    ucx-static \
                    ucx-xpmem \
                    libunwind \
                    libunwind-devel

    # Prefer Azure Linux's own builds of these over DOCA's.
    dnf install -y rshim ibdump
    install_doca_userspace_tools
fi

# Extract mofed version from mlnx-ofa_kernel-devel package
if [ "$ARCHITECTURE" = "aarch64" ]; then
    MOFED_VERSION=$(sudo dnf list installed | grep mlnx-ofa_kernel-hwe-devel | sed 's/.*\s\+\([0-9.]\+-[0-9]\+\)_.*/\1/')
else
    MOFED_VERSION=$(sudo dnf list installed | grep mlnx-ofa_kernel-devel | sed 's/.*\s\+\([0-9.]\+-[0-9]\+\)_.*/\1/')
fi
SOURCE_VERSION=$(ofed_info | sed -n '1,1p' | awk -F'-' 'OFS="-" {print $3,$4}' | tr -d ':')

# MOFED_VERSION refers to the RPM package version used in dnf install.
#   - Example: "24.10-20"
#   - Breakdown:
#       * 24.10  -> OFED major version series
#       * 20     -> RPM package release number (defined by the packager)
#
# SOURCE_VERSION refers to the upstream Mellanox source version, as reported by ofed_info.
#   - Example: "0.7.0"
#
echo "INSTALLED MOFED!! Release Version: ${MOFED_VERSION}, Source Version: ${SOURCE_VERSION}"

# Sanity check consumes the source package version printed by ofed_info. 
# Therefore, though we use release version in versions.json for dnf install, we need to write the SOURCE_VERSION to the component version file.
write_component_version "OFED" $SOURCE_VERSION

# Create systemd drop-in configuration for openibd.service
# This adds restart on failure and ensures it starts after udev settles
mkdir -p /etc/systemd/system/openibd.service.d
cat > /etc/systemd/system/openibd.service.d/override.conf <<EOF
[Unit]
After=systemd-udev-settle.service
Wants=systemd-udev-settle.service

[Service]
Restart=on-failure
RestartSec=5
EOF

systemctl daemon-reload
systemctl enable openibd
