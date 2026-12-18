#!/bin/bash
set -ex

source ${UTILS_DIR}/utilities.sh

if [[ "$DISTRIBUTION" == "ubuntu26.04" ]]; then
    echo "Ubuntu 26.04 uses the PMIx 5 stack bundled with HPC-X."
    exit 0
fi

pmix_metadata=$(get_component_config "pmix")
PMIX_MAJOR_VERSION=$(jq -r '.version' <<< "$pmix_metadata")
if [[ ! "${PMIX_MAJOR_VERSION}" =~ ^[0-9]+$ ]]; then
    echo "ERROR: Expected major version integer for pmix in versions.json, got '${PMIX_MAJOR_VERSION}'" >&2
    exit 1
fi

if [[ $DISTRIBUTION == *"ubuntu"* ]]; then
    UBUNTU_VERSION=$(cat /etc/os-release | grep VERSION_ID | cut -d= -f2 | cut -d\" -f2)

    if [ $UBUNTU_VERSION == 24.04 ]; then
        REPO=slurm-ubuntu-noble
        SIGNED_BY="/usr/share/keyrings/microsoft-prod.gpg"
    elif [ $UBUNTU_VERSION == 22.04 ]; then
        REPO=slurm-ubuntu-jammy
        SIGNED_BY="/etc/apt/trusted.gpg.d/microsoft-prod.gpg"
    else
        echo "$DISTRIBUTION not supported for pmix installation." >&2
        exit 1
    fi
    echo "deb [arch=$ARCHITECTURE_DISTRO signed-by=$SIGNED_BY] https://packages.microsoft.com/repos/$REPO/ insiders main" > /etc/apt/sources.list.d/slurm.list

    cp ${COMPONENT_DIR}/slurm-repo/slurm-u.pin /etc/apt/preferences.d/slurm-repository-pin-990
    ## This package is pre-installed in all hpc images used by cyclecloud, but if customer wants to
    ## use generic ubuntu marketplace image then this package sets up the right gpg keys for PMC.
    if [ ! -e /etc/apt/sources.list.d/microsoft-prod.list ]; then
        curl -sSL -O https://packages.microsoft.com/config/ubuntu/$UBUNTU_VERSION/packages-microsoft-prod.deb
        apt install -y ./packages-microsoft-prod.deb
        rm packages-microsoft-prod.deb
    fi
    apt update
    apt install -y "pmix=${PMIX_MAJOR_VERSION}.*" libevent-dev libhwloc-dev # libmunge-dev
    # Hold versions of packages to prevent accidental updates. Packages can still be upgraded explicitly by
    # '--allow-change-held-packages' flag.
    apt-mark hold pmix libevent-dev libhwloc-dev # libmunge-dev
    PMIX_VERSION=$(dpkg-query -W -f='${Version}\n' pmix)
    PMIX_UPSTREAM_VERSION=$(sed 's/^[0-9]*://; s/-.*//' <<< "${PMIX_VERSION}")
    if [[ ! -d "/opt/pmix/${PMIX_UPSTREAM_VERSION}" ]]; then
        echo "ERROR: Expected CycleCloud PMC pmix installation at /opt/pmix/${PMIX_UPSTREAM_VERSION} not found" >&2
        exit 1
    fi
elif [[ $DISTRIBUTION == "azurelinux3.0" ]]; then
    dnf -y install "pmix-${PMIX_MAJOR_VERSION}.*" "pmix-devel-${PMIX_MAJOR_VERSION}.*" "pmix-tools-${PMIX_MAJOR_VERSION}.*"
    dnf -y install hwloc-devel libevent-devel munge-devel
    dnf_pin_packages "pmix" "pmix-devel" "pmix-tools"
    PMIX_VERSION=$(rpm -q --qf '%{VERSION}-%{RELEASE}\n' pmix | sed 's/\.azl.*//')
else
    # RHEL-family: AlmaLinux, Rocky Linux, RHEL, etc.
    OS_MAJOR_VERSION=$(sed -n 's/^VERSION_ID="\([0-9]\+\).*/\1/p' /etc/os-release)
    cp ${COMPONENT_DIR}/slurm-repo/slurm-el${OS_MAJOR_VERSION}.repo /etc/yum.repos.d/slurm.repo

    if [ ! -e /etc/yum.repos.d/microsoft-prod.repo ];then
        curl -sSL -O https://packages.microsoft.com/config/rhel/${OS_MAJOR_VERSION}/packages-microsoft-prod.rpm
        dnf install -y --nogpgcheck ./packages-microsoft-prod.rpm
        rm packages-microsoft-prod.rpm
    fi

    if [[ $DISTRIBUTION == rhel* ]]; then
        dnf config-manager --set-enabled codeready-builder-for-rhel-${OS_MAJOR_VERSION}-${ARCHITECTURE}-rhui-rpms
    elif [[ $OS_MAJOR_VERSION == "9" ]]; then
        dnf config-manager --set-enabled crb
    elif  [[ $OS_MAJOR_VERSION == "8" ]]; then
        dnf config-manager --set-enabled powertools
    fi
    dnf update -y
    # Resolve the latest matching major-version PMIx strictly from the CycleCloud PMC [slurm] repo
    # so DNF cannot fall back to EPEL/OS pmix while still resolving runtime dependencies normally.
    PMIX_RPM=$(dnf repoquery --quiet --repo=slurm --latest-limit=1 --arch="${ARCHITECTURE}" \
        --qf '%{name}-%{version}-%{release}.%{arch}' "pmix-${PMIX_MAJOR_VERSION}.*")
    if [[ -z "${PMIX_RPM}" ]]; then
        echo "ERROR: could not find pmix-${PMIX_MAJOR_VERSION}.* in slurm repo" >&2
        exit 1
    fi
    dnf -y install "${PMIX_RPM}" hwloc-devel libevent-devel munge-devel
    # Lock pmix so subsequent dnf updates and verify_package_updates do not drift or break MPI RPATHs.
    dnf_pin_packages "pmix"
    PMIX_UPSTREAM_VERSION=$(rpm -q --qf '%{VERSION}\n' pmix)
    if [[ ! -d "/opt/pmix/${PMIX_UPSTREAM_VERSION}" ]]; then
        echo "ERROR: Expected CycleCloud PMC pmix installation at /opt/pmix/${PMIX_UPSTREAM_VERSION} not found" >&2
        exit 1
    fi
    PMIX_VERSION=$(rpm -q --qf '%{VERSION}-%{RELEASE}\n' pmix | sed 's/\.el[0-9].*//')
fi

write_component_version "PMIX" "${PMIX_VERSION}"
