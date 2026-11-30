#!/bin/bash
set -ex

source ${UTILS_DIR}/utilities.sh

# Read CUDA config from versions.json
cuda_metadata=$(get_component_config "cuda")
CUDA_DRIVER_VERSION=$(jq -r '.driver.version' <<< $cuda_metadata)
CUDA_SAMPLES_VERSION=$(jq -r '.samples.version' <<< $cuda_metadata)
CUDA_SAMPLES_SHA256=$(jq -r '.samples.sha256' <<< $cuda_metadata)
CUDA_SAMPLES_COMMIT=$(jq -r '.samples.commit // empty' <<< "$cuda_metadata")

# Download and build CUDA samples
TARBALL="v${CUDA_SAMPLES_VERSION}.tar.gz"
CUDA_SAMPLES_DOWNLOAD_URL=https://github.com/NVIDIA/cuda-samples/archive/refs/tags/${TARBALL}
download_and_verify ${CUDA_SAMPLES_DOWNLOAD_URL} ${CUDA_SAMPLES_SHA256}
tar -xvf ${TARBALL}
pushd ./cuda-samples-${CUDA_SAMPLES_VERSION}
mkdir build && cd build
CMAKE_OPTIONS=(-DCMAKE_CUDA_COMPILER=/usr/local/cuda/bin/nvcc)
if [[ -f ../cmake/InstallSamples.cmake ]]; then
	CMAKE_OPTIONS+=(-DCUDA_SAMPLES_INSTALL_DIR=/usr/local/cuda-${CUDA_DRIVER_VERSION}/samples)
fi
if [[ "$DISTRIBUTION" == "ubuntu26.04" && "$SKU" == "VR200" ]]; then
	CMAKE_OPTIONS+=("-DCMAKE_CUDA_ARCHITECTURES=100;110" -DCMAKE_BUILD_TYPE=Release)
fi
cmake "${CMAKE_OPTIONS[@]}" ..
make -j $(nproc)
if [[ -f ../cmake/InstallSamples.cmake ]]; then
	cmake --install .
else
	mv -vT ./Samples /usr/local/cuda-${CUDA_DRIVER_VERSION}/samples
fi
if [[ "$DISTRIBUTION" == "ubuntu26.04" && "$SKU" == "VR200" ]]; then
	# segmentationTreeThrust requires its test and reference PPM assets at
	# runtime. The CUDA Samples CMake install does not install these files.
	install -m 0644 \
		../cpp/2_Concepts_and_Techniques/segmentationTreeThrust/data/*.ppm \
		/usr/local/cuda-${CUDA_DRIVER_VERSION}/samples/
	write_repo_source_info "CUDA_SAMPLES" .. \
		--commit "$CUDA_SAMPLES_COMMIT" --ref "v${CUDA_SAMPLES_VERSION}"
	write_component_version "CUDA_SAMPLES" "$CUDA_SAMPLES_VERSION"
fi
popd
