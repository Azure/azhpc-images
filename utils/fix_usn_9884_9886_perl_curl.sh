#!/bin/bash
# In-place refresh fix-up for the December 2026 marketplace certification
# findings on the Ubuntu HPC images (U24 A100 / V100, 26.12.22):
#   - perl  USN-9884-1  https://ubuntu.com/security/notices/USN-9884-1
#   - curl  USN-9886-1  https://ubuntu.com/security/notices/USN-9886-1
# Every installed binary built from an affected source package is upgraded
# together (they pin each other's exact version) and verified to be at or above
# the fixed version. The kernel and HPC components are not touched; the script
# fails if the upgrade drags in a new kernel image. Non-Ubuntu images are a no-op.
#
# Usage (Packer): EXTRA_PROVISION_SCRIPT=utils/fix_usn_9884_9886_perl_curl.sh
#                 SKIP_PREREQUISITES=true REFRESH_MODE=true
set -euo pipefail

. /etc/os-release

if [[ "${ID}" != "ubuntu" ]]; then
    echo "USN-9884-1/USN-9886-1 apply to Ubuntu only (detected ${ID} ${VERSION_ID}); nothing to do."
    exit 0
fi

SOURCES=(perl curl)
declare -A FIXED_SOURCE_VERSIONS
case "${VERSION_ID}" in
    22.04) FIXED_SOURCE_VERSIONS=([perl]="5.34.0-3ubuntu1.13" [curl]="7.81.0-1ubuntu1.32") ;;
    24.04) FIXED_SOURCE_VERSIONS=([perl]="5.38.2-3.2ubuntu0.9" [curl]="8.5.0-2ubuntu10.17") ;;
    26.04) FIXED_SOURCE_VERSIONS=([perl]="5.40.1-7ubuntu0.7" [curl]="8.18.0-1ubuntu2.9") ;;
    *) echo "ERROR: no USN-9884-1/USN-9886-1 fixed versions known for Ubuntu ${VERSION_ID}"; exit 1 ;;
esac

export DEBIAN_FRONTEND=noninteractive
export NEEDRESTART_MODE=a
APT_OPTS=(-o DPkg::Lock::Timeout=600 -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold)

current_version() { dpkg-query -W -f='${Version}' "$1" 2>/dev/null || echo "none"; }
list_kernels() { find /boot -maxdepth 1 -name 'vmlinuz-*' 2>/dev/null | sort; }
list_packages() { dpkg-query -W -f='${binary:Package} ${Version}\n' | sort; }

# Installed binary packages built from source package $1.
binaries_of_source() {
    dpkg-query -W -f='${binary:Package} ${source:Package} ${db:Status-Status}\n' 2>/dev/null |
        awk -v src="$1" '$2 == src && $3 == "installed" { print $1 }'
}

declare -A FIXED_VERSIONS
UPGRADE_PACKAGES=()
for src in "${SOURCES[@]}"; do
    fixed="${FIXED_SOURCE_VERSIONS[${src}]}"
    mapfile -t binaries < <(binaries_of_source "${src}")
    if [[ ${#binaries[@]} -eq 0 ]]; then
        echo "No installed binaries from source ${src}; skipping."
        continue
    fi
    for pkg in "${binaries[@]}"; do
        version="$(current_version "${pkg}")"
        if dpkg --compare-versions "${version}" ge "${fixed}"; then
            echo "${pkg} ${version} already >= fixed ${fixed}; skipping."
        else
            echo "${pkg} ${version} < fixed ${fixed}; will upgrade."
            FIXED_VERSIONS[${pkg}]="${fixed}"
            UPGRADE_PACKAGES+=("${pkg}")
        fi
    done
done

if [[ ${#UPGRADE_PACKAGES[@]} -eq 0 ]]; then
    echo "No affected packages need upgrading on Ubuntu ${VERSION_ID}; nothing to do."
    exit 0
fi

KERNELS_BEFORE="$(list_kernels)"
PACKAGES_BEFORE="$(list_packages)"

# Third-party repos on HPC images can be flaky; tolerate update errors and
# rely on the version check below to decide success.
apt-get "${APT_OPTS[@]}" update || echo "WARNING: apt-get update reported errors; continuing"
apt-cache policy "${UPGRADE_PACKAGES[@]}"

apt-get "${APT_OPTS[@]}" install -y --only-upgrade "${UPGRADE_PACKAGES[@]}"

echo "Package changes made by this fix-up:"
diff <(echo "${PACKAGES_BEFORE}") <(list_packages) || true

failed=0
for pkg in "${UPGRADE_PACKAGES[@]}"; do
    version="$(current_version "${pkg}")"
    echo "${pkg} after: ${version}"
    if ! dpkg --compare-versions "${version}" ge "${FIXED_VERSIONS[${pkg}]}"; then
        echo "ERROR: ${pkg} ${version} is older than fixed version ${FIXED_VERSIONS[${pkg}]}"
        failed=1
    fi
done

NEW_KERNELS="$(comm -13 <(echo "${KERNELS_BEFORE}") <(list_kernels))"
if [[ -n "${NEW_KERNELS}" ]]; then
    echo "ERROR: upgrade installed new kernel image(s): ${NEW_KERNELS//$'\n'/ }"
    failed=1
fi

if [[ ${failed} -ne 0 ]]; then
    exit 1
fi

echo "USN-9884-1/USN-9886-1 remediated: $(for p in "${UPGRADE_PACKAGES[@]}"; do printf '%s=%s ' "${p}" "$(current_version "${p}")"; done)"
