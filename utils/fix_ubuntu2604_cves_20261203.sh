#!/bin/bash
# In-place refresh fix-up for the 2026-12-03 CVE scan of VR200 image 2612.01.4975.
# Upgrade installed non-ESM packages and verify their minimum fixed versions.
# Duplicate findings use the highest required version (pyjwt and bind9).
# Fixed versions checked against Ubuntu's resolute-security arm64 package index:
# https://ports.ubuntu.com/ubuntu-ports/dists/resolute-security/main/binary-arm64/Packages.xz
# Ubuntu Pro ESM findings (python3-pip) are excluded from this fix-up.
#
# Usage (Packer): EXTRA_PROVISION_SCRIPT=utils/fix_ubuntu2604_cves_20261203.sh
#                 SKIP_PREREQUISITES=true REFRESH_MODE=true
set -euo pipefail

. /etc/os-release
if [[ "${ID}" != ubuntu ]]; then
    echo "This fix-up applies to Ubuntu only (detected ${ID} ${VERSION_ID}); nothing to do."
    exit 0
fi
[[ "${VERSION_ID}" == 26.04 && "$(dpkg --print-architecture)" == arm64 ]] || {
    echo 'ERROR: this scan-specific fix-up requires Ubuntu 26.04 arm64.' >&2; exit 1;
}
[[ ${EUID} -eq 0 ]] || { echo 'Run as root.' >&2; exit 1; }

export DEBIAN_FRONTEND=noninteractive LC_ALL=C NEEDRESTART_MODE=l
APT_OPTS=(-o DPkg::Lock::Timeout=600 -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold)

is_installed() { [[ "$(dpkg-query -W -f='${db:Status-Status}' "$1" 2>/dev/null || true)" == installed ]]; }
current_version() { dpkg-query -W -f='${Version}' "$1" 2>/dev/null || echo none; }

declare -A FIXED_VERSIONS=()
INSTALLED_PACKAGES=()
UPGRADE_PACKAGES=()
while read -r pkg fixed; do
    FIXED_VERSIONS["$pkg"]="$fixed"
    if is_installed "$pkg"; then
        INSTALLED_PACKAGES+=("$pkg")
        version=$(current_version "$pkg")
        echo "${pkg} before: ${version} (fixed: ${fixed})"
        if dpkg --compare-versions "$version" lt "$fixed"; then
            UPGRADE_PACKAGES+=("$pkg")
        fi
    fi
done <<'EOF'
binutils-dev 2.46-3ubuntu2.1
libctf-nobfd0 2.46-3ubuntu2.1
binutils-common 2.46-3ubuntu2.1
libbinutils 2.46-3ubuntu2.1
libsframe3 2.46-3ubuntu2.1
binutils 2.46-3ubuntu2.1
libctf0 2.46-3ubuntu2.1
libgprofng0 2.46-3ubuntu2.1
binutils-aarch64-linux-gnu 2.46-3ubuntu2.1
libxi6 2:1.8.2-2ubuntu0.26.04.1
python3-jwt 2.10.1-4ubuntu1.5
libpcap0.8t64 1.10.6-1ubuntu1.2
libexpat1 2.7.4-1ubuntu0.3
libexpat1-dev 2.7.4-1ubuntu0.3
krb5-locales 1.22.1-2ubuntu4.3
libk5crypto3 1.22.1-2ubuntu4.3
libgssapi-krb5-2 1.22.1-2ubuntu4.3
libkrb5-3 1.22.1-2ubuntu4.3
libkrb5support0 1.22.1-2ubuntu4.3
libxrender1 1:0.9.12-1ubuntu0.26.04.1
python3-oauthlib 3.3.1-1ubuntu0.1
libcpanel-json-xs-perl 4.40-1ubuntu0.1
libgstreamer1.0-0 1.28.2-1ubuntu0.1
needrestart 3.11-1ubuntu2.26.04.1
perl-base 5.40.1-7ubuntu0.4
perl-modules-5.40 5.40.1-7ubuntu0.4
libperl5.40 5.40.1-7ubuntu0.4
perl 5.40.1-7ubuntu0.4
libc-gconv-modules-extra 2.43-2ubuntu2.7
libc6 2.43-2ubuntu2.7
libc-dev-bin 2.43-2ubuntu2.7
locales 2.43-2ubuntu2.7
libc6-dev 2.43-2ubuntu2.7
libc-bin 2.43-2ubuntu2.7
python3-pyasn1 0.6.3-1ubuntu0.2
python3-twisted 25.5.0-5ubuntu0.2
apt 3.2.1ubuntu0.1
libapt-pkg7.0 3.2.1ubuntu0.1
libmspack0t64 0.11-1.1ubuntu0.26.04.1
bind9-host 1:9.20.24-1ubuntu0.5
bind9-dnsutils 1:9.20.24-1ubuntu0.5
bind9-libs 1:9.20.24-1ubuntu0.5
libpcre2-8-0 10.46-1ubuntu0.1
libpcre2-32-0 10.46-1ubuntu0.1
libpcre2-posix3 10.46-1ubuntu0.1
libpcre2-16-0 10.46-1ubuntu0.1
libpcre2-dev 10.46-1ubuntu0.1
libxs-parse-keyword-perl 0.49-1ubuntu0.1
libxtst6 2:1.2.5-1ubuntu0.1
cifs-utils 2:7.4-1ubuntu0.26.04.4
u-boot-tools 2025.10-0ubuntu2.2
python3-urllib3 2.6.3-1ubuntu1.2
openssh-sftp-server 1:10.2p1-2ubuntu3.8
openssh-client 1:10.2p1-2ubuntu3.8
openssh-server 1:10.2p1-2ubuntu3.8
libcurl3t64-gnutls 8.18.0-1ubuntu2.8
libcurl4t64 8.18.0-1ubuntu2.8
curl 8.18.0-1ubuntu2.8
libx11-6 2:1.8.13-1ubuntu0.1
libx11-data 2:1.8.13-1ubuntu0.1
libx11-xcb1 2:1.8.13-1ubuntu0.1
libxml2-dev 2.15.2+dfsg-0.1ubuntu0.3
libxml2-16 2.15.2+dfsg-0.1ubuntu0.3
EOF

if [[ ${#INSTALLED_PACKAGES[@]} -eq 0 ]]; then
    echo 'No non-ESM packages from the CVE scan are installed; nothing to do.'
    exit 0
fi
if [[ ${#UPGRADE_PACKAGES[@]} -eq 0 ]]; then
    echo 'All installed non-ESM packages from the CVE scan already meet their fixed versions.'
    exit 0
fi

# Keep the existing HPC package holds and repository configuration.
# Tolerate third-party repository update errors; final version checks decide success.
apt-get "${APT_OPTS[@]}" update || echo 'WARNING: apt-get update reported errors; continuing'
apt-cache policy "${UPGRADE_PACKAGES[@]}"
apt-get "${APT_OPTS[@]}" install -y --only-upgrade --no-remove --no-install-recommends "${UPGRADE_PACKAGES[@]}"

failed=0
for pkg in "${INSTALLED_PACKAGES[@]}"; do
    version=$(current_version "$pkg")
    fixed=${FIXED_VERSIONS[$pkg]}
    echo "${pkg} after: ${version} (fixed: ${fixed})"
    if ! dpkg --compare-versions "$version" ge "$fixed"; then
        echo "ERROR: ${pkg} ${version} is older than fixed version ${fixed}" >&2
        failed=1
    fi
done
[[ ${failed} -eq 0 ]] || exit 1

apt-get "${APT_OPTS[@]}" check
echo 'Non-ESM CVE fix-up complete: all installed listed packages meet their minimum fixed versions.'
