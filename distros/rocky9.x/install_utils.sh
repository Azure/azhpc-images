#!/bin/bash
set -ex

source ${UTILS_DIR}/utilities.sh

# Install the "Microsoft TLS RSA Root G2" trust anchor before any HTTPS
# calls to Microsoft endpoints.
$COMPONENT_DIR/install_microsoft_tls_root_g2.sh

# Setup Microsoft package repositories. Rocky uses the native Rocky repo, while
# Moby packages currently come from the RHEL repo under a distinct repo ID.
curl https://packages.microsoft.com/config/rocky/9/prod.repo > ./microsoft-prod.repo
sed -i '/^\[/a priority=10' ./microsoft-prod.repo
curl https://packages.microsoft.com/config/rhel/9/prod.repo > ./microsoft-rhel-prod.repo
sed -i 's/^\[packages-microsoft-com-prod\]/[packages-microsoft-com-rhel-prod]/' ./microsoft-rhel-prod.repo
sed -i 's/^name=Microsoft Production/name=Microsoft RHEL Production/' ./microsoft-rhel-prod.repo
sed -i '/^\[/a priority=20' ./microsoft-rhel-prod.repo
# Copy the generated list to the sources.list.d directory
grep -lE '^\[(packages-microsoft-com-prod|packages-microsoft-com-rhel-prod)\]' /etc/yum.repos.d/*.repo 2>/dev/null | xargs -r sudo rm -f
sudo cp ./microsoft-prod.repo /etc/yum.repos.d/
sudo cp ./microsoft-rhel-prod.repo /etc/yum.repos.d/

dnf repolist

# Install wget, net-tools, and python3.12 early (needed for kernel downloads and utilities)
sudo dnf install -y wget \
               net-tools \
               python3.12

# Install Kernel dependencies
# Rocky 9.x kernel-devel installation requires complex fallback logic due to:
# 1. kernel-devel-matched may not always find exact match in active repositories
# 2. Azure VMs may run on kernel versions only available in vault mirrors
# 3. kernel-devel must exactly match running kernel for DKMS module builds (DOCA, ROCm drivers)
# 4. Dependency resolution requires dnf (not raw rpm) to handle perl-interpreter and other deps
#
# Strategy:
# - Try kernel-devel-matched first (best case - handles version matching automatically)
# - Fall back to vault mirror if exact match not found in standard repos
# - Fix symlinks if kernel-devel directory doesn't match expected path
# - Always use 'dnf install' for proper dependency resolution per repository policy
KERNEL=$(uname -r)
sudo dnf install -y kernel-devel-matched kernel-headers kernel-modules-extra --disableexcludes=main || true

# Check if exact kernel-devel for running kernel exists, if not try fallback mirror
if [ ! -d "/usr/src/kernels/${KERNEL//.x86_64/}.x86_64" ]; then
    echo "Exact kernel-devel not found in standard repos, trying Rocky vault mirror..."
    KERNEL_VERSION_SHORT=$(echo $KERNEL | sed 's/.el9_6.x86_64//')
    FALLBACK_URL="https://mirror.cse.umn.edu/rocky-vault/9.6/AppStream/x86_64/kickstart/Packages/k/kernel-devel-${KERNEL}.rpm"
    wget -q "$FALLBACK_URL" || echo "Warning: Could not download from fallback mirror"
    if [ -f "kernel-devel-${KERNEL}.rpm" ]; then
        # Use dnf to automatically resolve dependencies like perl-interpreter
        sudo dnf install -y "kernel-devel-${KERNEL}.rpm"
        rm -f "kernel-devel-${KERNEL}.rpm"
    fi
fi

# Fix kernel-devel symlinks if needed
if [ ! -e "/lib/modules/${KERNEL}/build" ] || [ ! -d "$(readlink -f /lib/modules/${KERNEL}/build 2>/dev/null)" ]; then
    # Prefer exact matching kernel-devel
    if [ -d "/usr/src/kernels/${KERNEL//.x86_64/}.x86_64" ]; then
        KERNEL_DEVEL_DIR="/usr/src/kernels/${KERNEL//.x86_64/}.x86_64"
    else
        # Fall back to any available kernel-devel
        KERNEL_DEVEL_DIR=$(ls -1d /usr/src/kernels/*.x86_64 2>/dev/null | head -1)
    fi

    if [ -n "$KERNEL_DEVEL_DIR" ] && [ -d "$KERNEL_DEVEL_DIR" ]; then
        echo "Fixing kernel build symlinks to point to: $KERNEL_DEVEL_DIR"
        sudo rm -f /lib/modules/${KERNEL}/build
        sudo rm -f /lib/modules/${KERNEL}/source
        sudo ln -s "$KERNEL_DEVEL_DIR" /lib/modules/${KERNEL}/build
        sudo ln -s "$KERNEL_DEVEL_DIR" /lib/modules/${KERNEL}/source
    fi
fi

sudo alternatives --install /usr/bin/python3 python3 /usr/bin/python3.9 20
sudo alternatives --install /usr/bin/python3 python3 /usr/bin/python3.12 10
sudo alternatives --set python3 /usr/bin/python3.9

# Install EPEL repository
dnf install -y epel-release

dnf install -y dnf-plugins-core

# Enable CRB (CodeReady Builder) repository for Rocky 9
# Required for CycleCloud Slurm installer compatibility (Rocky 8 uses 'powertools', Rocky 9 uses 'crb')
dnf config-manager --set-enabled crb

# Create 'powertools' alias for CRB repository to support CycleCloud Slurm installer
# CycleCloud's installer is hardcoded for Rocky 8 and tries to enable 'powertools'
# This alias allows that command to succeed without modification to CycleCloud
cat > /etc/yum.repos.d/powertools.repo <<'EOF'
[powertools]
name=Rocky Linux $releasever - PowerTools (CRB alias)
mirrorlist=https://mirrors.rockylinux.org/mirrorlist?arch=$basearch&repo=CRB-$releasever
#baseurl=http://dl.rockylinux.org/$contentdir/$releasever/CRB/$basearch/os/
gpgcheck=1
enabled=1
countme=1
gpgkey=file:///etc/pki/rpm-gpg/RPM-GPG-KEY-Rocky-9
EOF

# Install pre-reqs and development tools
dnf groupinstall -y --exclude=jna "Development Tools"
dnf install -y numactl \
    numactl-devel \
    libxml2-devel \
    byacc \
    bc \
    python3-devel \
    python3-setuptools \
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
    azure-vm-utils \
    libdrm-devel \
    dos2unix \
    azcopy \
    lvm2

# Install environment-modules 5.3.0
wget https://dl.rockylinux.org/vault/rocky/9.6/BaseOS/x86_64/os/Packages/e/environment-modules-5.3.0-1.el9.x86_64.rpm
dnf install -y environment-modules-5.3.0-1.el9.x86_64.rpm
rm -f environment-modules-5.3.0-1.el9.x86_64.rpm

## Install kernel-abi-stablelists (needed by DOCA)
dnf install -y kernel-abi-stablelists

## Install EPEL packages (pssh, dkms, subunit, subunit-devel)
dnf install -y pssh dkms subunit subunit-devel

if sku_uses_ipoib; then
    echo ib_ipoib | sudo tee /etc/modules-load.d/ib_ipoib.conf
fi

# Install Hyper-V KVP daemon and copy the KVP client
$COMPONENT_DIR/install_hyperv_kvp.sh
$COMPONENT_DIR/copy_kvp_client.sh

# copy torset tool
$COMPONENT_DIR/copy_torset_tool.sh
