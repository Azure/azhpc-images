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

# The upstream MCR images (mcr.microsoft.com/aznhc/*) are refreshed infrequently
# and lag behind main, so build the container locally from the pinned commit.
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

if [ "${BUILD_TYPE}" = "cuda" ] && [ "${SKU}" = "V100" ]; then
    # The runtime stage installs the newest libnccl2, which apt resolves to a
    # CUDA 13 build that has no Volta (sm_70) kernels and breaks V100 NCCL checks.
    # Pin NCCL to its CUDA 12 build, which still ships sm_70.
    cat > ./dockerfile/libnccl2-cuda12.pref <<'EOF'
Package: libnccl2
Pin: version /\+cuda12\./
Pin-Priority: 1001
EOF
    sed -i '/^FROM .*-runtime-/a COPY dockerfile/libnccl2-cuda12.pref /etc/apt/preferences.d/libnccl2-cuda12' ./dockerfile/${DOCKERFILE}
    grep -q 'preferences.d/libnccl2-cuda12' ./dockerfile/${DOCKERFILE}
elif [ "${BUILD_TYPE}" = "rocm" ]; then
    # docker build has no GPU access, so RCCL falls back to compiling for ~13
    # default gfx targets, which takes hours. Limit it like install_rccl.sh does.
    sed -i 's#-DCMAKE_INSTALL_PREFIX=/opt/rccl \.\.#-DCMAKE_INSTALL_PREFIX=/opt/rccl -DAMDGPU_TARGETS="gfx90a;gfx942" -DGPU_TARGETS="gfx90a;gfx942" ..#' ./dockerfile/${DOCKERFILE}
    grep -q 'DGPU_TARGETS="gfx90a;gfx942"' ./dockerfile/${DOCKERFILE}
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