#!/bin/bash
set -ex

# Use the domain name received from the DHCP server as DNS search domain
# https://github.com/systemd/systemd/pull/32194
# https://github.com/microsoft/azurelinux/pull/8741
cat << EOF > /etc/systemd/networkd.conf
[Network]
#SpeedMeter=no
#SpeedMeterIntervalSec=10sec
#ManageForeignRoutingPolicyRules=yes
#ManageForeignRoutes=yes
#RouteTable=

[DHCPv4]
#DUIDType=vendor
#DUIDRawData=
UseDomains=yes

[DHCPv6]
#DUIDType=vendor
#DUIDRawData=
UseDomains=yes
EOF

if [[ "${AZHPC_DEFER_NETWORK_RESTART:-false}" == "true" ]]; then
    # Packer applies this configuration at its controlled post-install reboot.
    echo "Deferring systemd-networkd restart until the post-install reboot."
else
    systemctl restart systemd-networkd
fi
systemctl is-active systemd-networkd

# Reset kernel firewall defaults
# AL3 has an iptables systemd service that sets firewalls rules
# from the following files:
# /etc/systemd/scripts/ip4save
# /etc/systemd/scripts/ip6save

# Stop iptables service
systemctl stop iptables
systemctl disable iptables

# Reset defaults
iptables -P INPUT ACCEPT
iptables -P OUTPUT ACCEPT
iptables -P FORWARD ACCEPT

if [[ "${AZHPC_DEFER_NETWORK_RESTART:-false}" == "true" ]]; then
    cat /proc/sys/kernel/random/boot_id > /var/tmp/azhpc-network-config.boot-id
fi
