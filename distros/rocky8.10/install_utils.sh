#!/bin/bash
set -ex

source ${UTILS_DIR}/utilities.sh

# Install the "Microsoft TLS RSA Root G2" trust anchor before any HTTPS
# calls to Microsoft endpoints.
$COMPONENT_DIR/install_microsoft_tls_root_g2.sh

# Setup Microsoft package repositories. Rocky uses the native Rocky repo, while
# Moby packages currently come from the RHEL repo under a distinct repo ID.
curl https://packages.microsoft.com/config/rocky/8/prod.repo > ./microsoft-prod.repo
sed -i '/^\[/a priority=10' ./microsoft-prod.repo
sed -i '/^\[/a module_hotfixes=1' ./microsoft-prod.repo
curl https://packages.microsoft.com/config/rhel/8/prod.repo > ./microsoft-rhel-prod.repo
sed -i 's/^\[packages-microsoft-com-prod\]/[packages-microsoft-com-rhel-prod]/' ./microsoft-rhel-prod.repo
sed -i 's/^name=Microsoft Production/name=Microsoft RHEL Production/' ./microsoft-rhel-prod.repo
sed -i '/^\[/a priority=20' ./microsoft-rhel-prod.repo
# Microsoft's moby-runc rpm declares `Provides: runc`, and `runc` is a
# `container-tools` module artifact in AppStream. dnf modular filtering
# would therefore hide every moby-runc-*.el8 rpm and break moby-engine
# install. Mark the RHEL MS repo as a hot-fix source to bypass modular
# filtering for its rpms only, without disturbing container-tools.
sed -i '/^\[/a module_hotfixes=1' ./microsoft-rhel-prod.repo
# Copy the generated list to the sources.list.d directory
grep -lE '^\[(packages-microsoft-com-prod|packages-microsoft-com-rhel-prod)\]' /etc/yum.repos.d/*.repo 2>/dev/null | xargs -r sudo rm -f
sudo cp ./microsoft-prod.repo /etc/yum.repos.d/
sudo cp ./microsoft-rhel-prod.repo /etc/yum.repos.d/

dnf repolist

# Install wget as Rocky Linux 8.10 does not have it by default
sudo dnf install -y wget

# Install net-tools as Rocky Linux 8.10 does not have ifconfig by default
sudo dnf install -y net-tools

# Install Kernel dependencies
KERNEL=$(uname -r)

# Download and install kernel packages using dnf to resolve dependencies
wget --retry-connrefused --tries=3 --waitretry=5 https://dl.rockylinux.org/pub/rocky/8.10/BaseOS/x86_64/os/Packages/k/kernel-devel-${KERNEL}.rpm
wget --retry-connrefused --tries=3 --waitretry=5 https://dl.rockylinux.org/pub/rocky/8.10/BaseOS/x86_64/os/Packages/k/kernel-headers-${KERNEL}.rpm
wget --retry-connrefused --tries=3 --waitretry=5 https://dl.rockylinux.org/pub/rocky/8.10/BaseOS/x86_64/os/Packages/k/kernel-modules-extra-${KERNEL}.rpm || true

# Use dnf localinstall to automatically resolve and install dependencies (e.g., perl-interpreter)
sudo dnf install -y kernel-devel-${KERNEL}.rpm kernel-headers-${KERNEL}.rpm || true
# kernel-modules-extra may not exist for all kernels, so install separately with || true
sudo dnf install -y kernel-modules-extra-${KERNEL}.rpm 2>/dev/null || true

rm -f kernel-devel-${KERNEL}.rpm kernel-headers-${KERNEL}.rpm kernel-modules-extra-${KERNEL}.rpm

# Install EPEL repository
dnf install -y epel-release

dnf install -y dnf-plugins-core

# Install pre-reqs and development tools
dnf groupinstall -y --exclude=jna "Development Tools"
dnf install -y numactl \
    numactl-devel \
    libxml2-devel \
    byacc \
    bc \
    python3.11-pyyaml \
    gtk2 \
    atk \
    cairo \
    tcl \
    tk \
    m4 \
    glibc-devel \
    libudev-devel \
    binutils \
    binutils-devel \
    selinux-policy-devel \
    nfs-utils \
    fuse-libs \
    libpciaccess \
    cmake \
    libnl3-devel \
    libsecret \
    rpm-build \
    make \
    check \
    check-devel \
    lsof \
    kernel-rpm-macros \
    tcsh \
    gcc-gfortran \
    perl \
    libdrm-devel \
    json-c-devel \
    dos2unix \
    azcopy \
    lvm2

# Install environment-modules 4.5.2
wget https://dl.rockylinux.org/pub/rocky/8.10/BaseOS/x86_64/os/Packages/e/environment-modules-4.5.2-4.el8.x86_64.rpm
dnf install -y environment-modules-4.5.2-4.el8.x86_64.rpm
rm -f environment-modules-4.5.2-4.el8.x86_64.rpm

## Install kernel-abi-stablelists (needed by DOCA)
dnf install -y kernel-abi-stablelists

## Install EPEL packages (pssh, dkms, subunit, subunit-devel)
dnf install -y pssh dkms subunit subunit-devel

git clone --depth 1 https://github.com/Azure/azure-vm-utils.git /tmp/azure-vm-utils
pushd /tmp/azure-vm-utils
mkdir build && cd build
cmake -DENABLE_TESTS=0 ..
make
make install
popd
rm -rf /tmp/azure-vm-utils

if sku_uses_ipoib; then
    echo ib_ipoib | sudo tee /etc/modules-load.d/ib_ipoib.conf
fi

# Install Hyper-V KVP daemon and copy the KVP client
$COMPONENT_DIR/install_hyperv_kvp.sh
$COMPONENT_DIR/copy_kvp_client.sh

# copy torset tool
$COMPONENT_DIR/copy_torset_tool.sh
