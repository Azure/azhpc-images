#!/bin/bash
set -ex

if [[ $DISTRIBUTION == "ubuntu22.04" ]]; then
    # Install Dependencies
    pip3 install -U netifaces
    pip3 install -U PyYAML

    # Disable some unneeded services by default (administrators can re-enable if desired)
    systemctl disable ufw
elif [[ $DISTRIBUTION == "ubuntu24.04" ]] || [[ $DISTRIBUTION == "ubuntu26.04" ]]; then
    apt install -y python3-netifaces
    apt install -y python3-yaml
    systemctl disable ufw
elif [[ $DISTRIBUTION == almalinux* ]] || [[ $DISTRIBUTION == rocky* ]] || [[ $DISTRIBUTION == rhel* ]]; then
    if [[ $DISTRIBUTION == almalinux8.10 ]] || [[ $DISTRIBUTION == rhel8* ]]; then 
        # Disable some unneeded services by default (administrators can re-enable if desired)

        # Rocky Linux 8 does not have firewalld
        systemctl disable firewalld
    fi
    # Remove auoms if exists - Prevent CPU utilization by auoms
    if dnf list installed azsec-monitor >/dev/null 2>&1; then dnf remove -y azsec-monitor; fi
elif [[ $DISTRIBUTION == "azurelinux3.0" ]]; then
    if dnf list installed azsec-monitor >/dev/null 2>&1; then dnf remove -y azsec-monitor; fi
fi

if [[ "${NVLINK_RACKSCALE,,}" == "true" ]]; then
    echo "net.core.rmem_max = 2147483647" >> /etc/sysctl.conf
    echo "net.core.wmem_max = 2147483647" >> /etc/sysctl.conf
    echo "net.ipv4.tcp_rmem = 4096 67108864 1073741824" >> /etc/sysctl.conf
    echo "net.ipv4.tcp_wmem = 4096 67108864 1073741824" >> /etc/sysctl.conf

    echo "NUMAPolicy=bind" | tee -a /etc/systemd/system.conf
    echo "NUMAMask=0-1" | tee -a /etc/systemd/system.conf
fi


# Update memory limits
cat << EOF >> /etc/security/limits.conf
*               hard    memlock         unlimited
*               soft    memlock         unlimited
*               hard    nofile          1048576
*               soft    nofile          1048576
*               hard    stack           unlimited
*               soft    stack           unlimited
EOF

if [[ $DISTRIBUTION == almalinux* ]] || [[ $DISTRIBUTION == rocky* ]] || [[ $DISTRIBUTION == rhel* ]]; then
    echo "DefaultLimitMEMLOCK=infinity" | sudo tee -a /etc/systemd/system.conf
    echo "DefaultLimitMEMLOCK=infinity" | sudo tee -a /etc/systemd/user.conf
    sudo systemctl daemon-reexec

    # Use latency-performance extended with disk readahead and disabled NUMA balancing.
    # On EL8, the default virtual-guest/throughput-performance profile sets
    # sched_wakeup_granularity_ns=15ms, starving UCX's async wireup thread during
    # Intel MPI's pmi_shm_netmod startup (ud_ep.c:298 timeouts).
    if ! command -v tuned-adm >/dev/null 2>&1; then
        dnf install -y tuned
    fi
    if [[ -d /etc/tuned/profiles ]]; then
        TUNED_PROFILE_DIR="/etc/tuned/profiles/azure-hpc"
    else
        TUNED_PROFILE_DIR="/etc/tuned/azure-hpc"
    fi
    mkdir -p "${TUNED_PROFILE_DIR}"
    cat <<'EOF' > "${TUNED_PROFILE_DIR}/tuned.conf"
[main]
summary=Optimize for Azure HPC and AI compute workloads
include=latency-performance

[disk]
readahead=>4096

[sysctl]
kernel.numa_balancing=0
EOF
    systemctl enable --now tuned
    tuned-adm profile azure-hpc
fi

# Enable reclaim mode
echo "vm.zone_reclaim_mode = 1" >> /etc/sysctl.conf
echo "net.ipv4.neigh.default.gc_thresh1 = 4096" >> /etc/sysctl.conf
echo "net.ipv4.neigh.default.gc_thresh2 = 8192" >> /etc/sysctl.conf
echo "net.ipv4.neigh.default.gc_thresh3 = 16384" >> /etc/sysctl.conf
echo "sunrpc.tcp_max_slot_table_entries = 128" >> /etc/sysctl.conf

## Systemd service for starting sunrpc and adding setting parameters
cat <<EOF >/usr/sbin/sunrpc_tcp_settings.sh
#!/bin/bash

modprobe sunrpc
sysctl -p
EOF

chmod 755 /usr/sbin/sunrpc_tcp_settings.sh

cat <<EOF >/etc/systemd/system/sunrpc_tcp_settings.service
[Unit]
Description=Set sunrpc tcp settings

[Service]
User=root
Type=oneshot
ExecStart=/usr/sbin/sunrpc_tcp_settings.sh
RemainAfterExit=true

[Install]
WantedBy=multi-user.target
EOF

systemctl enable sunrpc_tcp_settings
systemctl start sunrpc_tcp_settings
systemctl is-active --quiet sunrpc_tcp_settings

error_code=$?
if [ ${error_code} -ne 0 ]
then
    echo "sunrpc_tcp_settings service inactive!"
    exit ${error_code}
fi

# Setting Linux NFS read-ahead limits
# Reference: 
#    https://learn.microsoft.com/en-us/azure/azure-netapp-files/performance-linux-nfs-read-ahead
#    https://learn.microsoft.com/en-us/azure/storage/blobs/secure-file-transfer-protocol-support-how-to?tabs=azure-portal
cat > /etc/udev/rules.d/90-nfs-readahead.rules << EOM
SUBSYSTEM=="bdi", \
ACTION=="add", \
PROGRAM="/usr/bin/awk -v bdi=\$kernel 'BEGIN{ret=1} {if (\$\$4 == bdi) {ret=0}} END{exit ret}' /proc/fs/nfsfs/volumes", \
ATTR{read_ahead_kb}="15360"
EOM

udevadm control --reload
