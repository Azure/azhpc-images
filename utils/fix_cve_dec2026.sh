#!/bin/bash
# In-place refresh fix-up for the December 2026 vulnerability findings on the
# Ubuntu HPC images (U24 A100 / V100):
#   - Marketplace certification: perl (USN-9884-1), curl (USN-9886-1)
#   - Internal vuln scan of 2612.23.5331: samba, talloc, shadow, avahi, vim,
#     libgd2, setuptools, gdk-pixbuf, python3.12, dpkg, wget, patch, libbpf,
#     sudo, binutils, pango1.0, gcc-13, gcc-14
# Every installed binary built from an affected source package is upgraded
# together (they pin each other's exact version) and its *source* version is
# verified to be at or above the fixed version (binary versions can differ from
# the source, e.g. libldb2 from src:samba). The kernel and HPC components are
# not touched; the script fails if the upgrade drags in a new kernel image.
# Only fixes from the public Ubuntu archive are applied (no Ubuntu Pro/ESM).
# Non-Ubuntu images are a no-op.
#
# Usage (Packer): EXTRA_PROVISION_SCRIPT=utils/fix_cve_dec2026.sh
#                 SKIP_PREREQUISITES=true REFRESH_MODE=true
set -euo pipefail

. /etc/os-release

if [[ "${ID}" != "ubuntu" ]]; then
    echo "Dec 2026 CVE fix-up applies to Ubuntu only (detected ${ID} ${VERSION_ID}); nothing to do."
    exit 0
fi

# "<source package> <fixed source version>" per release. These are source
# versions (Ubuntu CVE tracker), which can differ from binary versions shown by
# scanners (e.g. libbpf1 is 1:1.3.0-... but src:libbpf is 1.3.0-...).
case "${VERSION_ID}" in
    22.04)
        FIXES="
perl        5.34.0-3ubuntu1.13
curl        7.81.0-1ubuntu1.32
"
        ;;
    24.04)
        FIXES="
perl        5.38.2-3.2ubuntu0.9
curl        8.5.0-2ubuntu10.17
samba       2:4.19.5+dfsg-4ubuntu9.12
talloc      2.4.2-1ubuntu0.1
shadow      1:4.13+dfsg1-4ubuntu3.4
avahi       0.8-13ubuntu6.3
vim         2:9.1.0016-1ubuntu7.22
libgd2      2.3.3-9ubuntu5.1
setuptools  68.1.2-2ubuntu1.3
gdk-pixbuf  2.42.10+dfsg-3ubuntu3.4
python3.12  3.12.3-1ubuntu0.19
dpkg        1.22.6ubuntu6.7
wget        1.21.4-1ubuntu4.6
patch       2.7.6-7ubuntu0.24.04.2
libbpf      1.3.0-2ubuntu0.1
sudo        1.9.15p5-3ubuntu5.24.04.5
binutils    2.42-4ubuntu2.12
pango1.0    1.52.1+ds-1ubuntu0.24.04.1
gcc-13      13.3.0-6ubuntu2~24.04.2
gcc-14      14.2.0-4ubuntu2~24.04.2
"
        ;;
    26.04)
        FIXES="
perl        5.40.1-7ubuntu0.7
curl        8.18.0-1ubuntu2.9
"
        ;;
    *) echo "ERROR: no Dec 2026 fixed versions known for Ubuntu ${VERSION_ID}"; exit 1 ;;
esac

export DEBIAN_FRONTEND=noninteractive
export NEEDRESTART_MODE=a
APT_OPTS=(-o DPkg::Lock::Timeout=600 -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold)

list_kernels() { find /boot -maxdepth 1 -name 'vmlinuz-*' 2>/dev/null | sort; }
list_packages() { dpkg-query -W -f='${binary:Package} ${Version}\n' | sort; }
source_version() { dpkg-query -W -f='${source:Version}' "$1" 2>/dev/null || echo "none"; }

# Installed binary packages built from source package $1.
binaries_of_source() {
    dpkg-query -W -f='${binary:Package} ${source:Package} ${db:Status-Status}\n' 2>/dev/null |
        awk -v src="$1" '$2 == src && $3 == "installed" { print $1 }'
}

declare -A FIXED_VERSIONS
UPGRADE_PACKAGES=()
while read -r src fixed; do
    [[ -n "${src}" ]] || continue
    mapfile -t binaries < <(binaries_of_source "${src}")
    if [[ ${#binaries[@]} -eq 0 ]]; then
        echo "No installed binaries from source ${src}; skipping."
        continue
    fi
    for pkg in "${binaries[@]}"; do
        version="$(source_version "${pkg}")"
        if dpkg --compare-versions "${version}" ge "${fixed}"; then
            echo "${pkg} (src:${src} ${version}) already >= fixed ${fixed}; skipping."
        else
            echo "${pkg} (src:${src} ${version}) < fixed ${fixed}; will upgrade."
            FIXED_VERSIONS[${pkg}]="${fixed}"
            UPGRADE_PACKAGES+=("${pkg}")
        fi
    done
done <<< "${FIXES}"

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
    version="$(source_version "${pkg}")"
    echo "${pkg} after: src ${version}"
    if ! dpkg --compare-versions "${version}" ge "${FIXED_VERSIONS[${pkg}]}"; then
        echo "ERROR: ${pkg} source version ${version} is older than fixed version ${FIXED_VERSIONS[${pkg}]}"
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

echo "Dec 2026 CVE fix-up complete: ${#UPGRADE_PACKAGES[@]} package(s) upgraded."
