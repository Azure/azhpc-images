#!/bin/bash

set -ex

source ${UTILS_DIR}/utilities.sh

aznhc_metadata=$(get_component_config "aznhc")
AZHC_VERSION=$(jq -r '.version' <<< $aznhc_metadata)
AZHC_DOWNLOAD_URL=$(jq -r '.url' <<< $aznhc_metadata)
AZHC_COMMIT=$(jq -r '.commit' <<< $aznhc_metadata)
AZHC_REF=$(jq -r '.ref // "main"' <<< $aznhc_metadata)

DEST_TEST_DIR=/opt/azurehpc/test
AZHC_DIR=${DEST_TEST_DIR}/azurehpc-health-checks
GPU_PLAT=$1

# The upstream MCR images (mcr.microsoft.com/aznhc/*) are no longer refreshed,
# so build the container locally from the pinned source commit instead.
# build_image.sh tags the result with the same MCR name run-health-checks.sh uses.
if [ "${GPU_PLAT}" = "AMD" ]; then
    BUILD_TYPE=rocm
    DOCKERFILE=azure-rocm-nhc.dockerfile
elif [ "${ARCHITECTURE:-$(uname -m)}" = "aarch64" ]; then
    BUILD_TYPE=cuda-arm
    DOCKERFILE=azure-nvrt-nhc-aarch64.dockerfile
else
    BUILD_TYPE=cuda
    DOCKERFILE=azure-nvrt-nhc.dockerfile
fi

mkdir -p ${DEST_TEST_DIR}
rm -rf ${AZHC_DIR}
git clone --branch ${AZHC_REF} ${AZHC_DOWNLOAD_URL} ${AZHC_DIR}

pushd ${AZHC_DIR}
git checkout ${AZHC_COMMIT}
write_repo_source_info "AZ_HEALTH_CHECKS" . \
    --commit "${AZHC_COMMIT}" \
    --ref "${AZHC_REF}"
rm -rf .git

rm ./triggerGHR/triggerGHR.sh
cp $COMPONENT_DIR/trigger_aznhc_GHR.sh ./triggerGHR/triggerGHR.sh
dos2unix ./triggerGHR/config/*
chmod +x ./triggerGHR/triggerGHR.sh
chmod +x ./dockerfile/*.sh

if [ "${GPU_PLAT}" != "AMD" ]; then
    # conf/ is baked into the image, so patch it before building
    sed -i 's#\* || check_nccl_allreduce 431.0 1 16G $AZ_NHC_ROOT/topofiles/ndv5-topo.xml#\* || check_nccl_allreduce 431.0 1 16G#' ./conf/nd96isr_h200_v5.conf
    sed -i 's#\* || check_nccl_allreduce 460.0 1 16G $AZ_NHC_ROOT/topofiles/ndv5-topo.xml#\* || check_nccl_allreduce 460.0 1 16G#' ./conf/nd96isr_h100_v5.conf
fi

./dockerfile/build_image.sh ${BUILD_TYPE}

# Drop base images and build cache to keep the VM image small.
# Layers still used by the final aznhc image are kept by docker.
for base_image in $(awk 'toupper($1) == "FROM" {print $2}' ./dockerfile/${DOCKERFILE}); do
    docker rmi ${base_image} || true
done
docker builder prune -af
docker image prune -f
popd

write_component_version "AZ_HEALTH_CHECKS" ${AZHC_VERSION}