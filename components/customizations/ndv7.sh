#!/bin/bash
set -ex

# Place NDv7 customizations under /opt/microsoft/ndv7
mkdir -p /opt/microsoft/ndv7

## load nvidia-peermem module
modprobe nvidia-peermem

# Use the full four-GPU/eight-NIC VR NVL72 topology copied by SKU setup.
# It declares C2C 63423 MB/s x 7, 36 NVLinks, and fixed NIC rail/plane IDs.
# Runtime network-plugin rail/plane IDs must agree with this file.
TOPO_FILE=/opt/microsoft/ndv7/topo.xml
[[ -s /opt/microsoft/ndv7-topo.xml ]]
ln -sfn /opt/microsoft/ndv7-topo.xml "$TOPO_FILE"

## Set NCCL configuration file for NDv7
cat > /etc/nccl.conf <<EOF
NCCL_TOPO_FILE=$TOPO_FILE
EOF
