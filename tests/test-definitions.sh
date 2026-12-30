#!/bin/bash

function exit_on_error {
    if ! [[ -n "$HPC_DEBUG" && "$HPC_DEBUG" == "-d" ]]; then exit -1; fi
}

# check if the file is present
function check_exists {
    ls $1
    if [ $? -eq 0 ]
    then
        echo "$1 [OK]"
    else
        echo "*** ${FUNCNAME[1]} Error - $1 not found!" >&2
        exit_on_error
    fi
}

function report_check_result {
    local caller=$1
    local exit_code=$2
    local ok_message=$3
    local error_message=$4
    local output=${5:-}

    if [ "${exit_code}" -eq 0 ]; then
        echo "[OK] : ${ok_message}"
    else
        echo "*** ${caller}: Error - ${error_message}!" >&2
        if [[ -n "${output}" ]]; then
            echo "${output}" >&2
        fi
        echo "*** Failed with exit code - ${exit_code}" >&2
        exit_on_error
    fi
}

# check exit code
function check_exit_code {
    local exit_code=$?
    report_check_result "${FUNCNAME[1]}" "${exit_code}" "$1" "$2"
}

function run_command_and_check_exit_code {
    local ok_message=$1
    local error_message=$2
    shift 2

    local output
    output=$("$@" 2>&1)
    local exit_code=$?
    report_check_result "${FUNCNAME[1]}" "${exit_code}" "${ok_message}" "${error_message}" "${output}"
}

function run_with_sudo_if_needed {
    if [[ "$(id -u)" -eq 0 ]]; then
        "$@"
    else
        sudo -n "$@"
    fi
}

function find_system_command {
    local command_name=$1
    local candidate

    if candidate=$(command -v "${command_name}" 2>/dev/null); then
        echo "${candidate}"
        return 0
    fi

    for candidate in "/usr/sbin/${command_name}" "/sbin/${command_name}" "/usr/bin/${command_name}" "/bin/${command_name}"; do
        if [[ -x "${candidate}" ]]; then
            echo "${candidate}"
            return 0
        fi
    done

    return 1
}

function ver { 
    printf "10#%03d%03d%03d" $(echo "$1" | tr '.' ' '); 
}

# Private helper that matches NCv6.
function _is_ncv6_sku {
    local ncv6_sizes="standard_nc.*_rtxpro6000bse_v6"
    [[ "${VMSIZE}" =~ ^($ncv6_sizes)$ ]]
}

function _is_vr200_sku {
    local vm_size="${VMSIZE:-}"
    vm_size="${vm_size,,}"

    [[ "${SKU:-}" == "VR200" || "${vm_size}" == "standard_nd168isr_vr_nvl72_v7" || "${vm_size}" == "nd144isr_eth_vr200_metal_v6" ]]
}

function is_nvlink_rackscale_family {
    local vm_size="${VMSIZE:-}"
    vm_size="${vm_size,,}"

    case "${SKU_FAMILY:-${SKU:-}}" in
        nvlink_rackscale_family|GB200|GB300|VR200) return 0 ;;
    esac

    case "${vm_size}" in
        standard_nd128is*_gb[2-3]00_v6|standard_nd168isr_vr_nvl72_v7|nd144isr_eth_gb200_metal_v6|nd144isr_eth_vr200_metal_v6) return 0 ;;
        *) return 1 ;;
    esac
}

# Whether the current SKU has NVLink.
function has_nvlink {
    ! _is_ncv6_sku
}

# Private helper that matches current MRC scope.
# MRC currently applies to baremetal_1p regardless of SKU.
function _is_mrc_network {
    [[ "${TARGET_NODE_TYPE:-azure_vm_regular}" == "baremetal_1p" ]]
}

# Return current network mode for this build target.
# Values:
#   - no_rdma: no RDMA-capable fabric (e.g. NCv6)
#   - mrc : MRC network mode (currently baremetal_1p)
#   - ib  : regular InfiniBand-capable path
function sku_network_mode {
    if _is_ncv6_sku; then
        echo "no_rdma"
    elif _is_mrc_network; then
        echo "mrc"
    else
        echo "standard_ib"
    fi
}

# Whether this SKU uses UCX as its MPI transport layer.
# Backward-compatible: only "no_rdma" (NCv6) disables UCX.
function sku_uses_ucx {
    ! [[ "$(sku_network_mode)" == "no_rdma" ]]
}

function sku_uses_ipoib {
    [[ "${TARGET_NODE_TYPE:-azure_vm_regular}" != "baremetal_3p" && "$(sku_network_mode)" == "standard_ib" ]]
}

# Whether the current SKU is NVSwitch-based (NDv4 A100 and NDv5 H100/H200).
# Used to gate Fabric Manager checks and bring-up, since cuInit() returns
# CUDA_ERROR_SYSTEM_NOT_READY on these SKUs until FM finishes NVLink fabric
# setup. GB200/GB300 use NVLink5 / a separate IMEX flow and are not included.
function sku_has_nvswitch {
    local nvswitch_sizes="standard_nd96.*v4|standard_nd96is.*_h[12]00_v5"
    [[ "${VMSIZE}" =~ ^($nvswitch_sizes)$ ]]
}

# verify OFED installation
function verify_ofed_installation {
    # verify OFED installation
    if command -v ofed_info >/dev/null 2>&1; then
        ofed_info | grep ${VERSION_OFED}
    else
        # DOCA >= 3.6 no longer ships ofed_info.
        { rpm -q --qf '%{VERSION}-%{RELEASE}\n' mlnx-ofa_kernel 2>/dev/null ||
          dpkg-query -W -f='${Version}\n' mlnx-ofed-kernel-utils 2>/dev/null; } | grep -F "${VERSION_OFED}"
    fi
    check_exit_code "OFED installed" "OFED not installed"
}

# verify IB device status
function verify_ib_device_status {
    # verify IB device is listed
    lspci | grep "Infiniband controller\|Network controller"
    check_exit_code "IB device is listed" "IB device not found"

    ibstatus | grep "LinkUp"
    check_exit_code "IB devices are active and LinkUp" "IB Link is DOWN"

    ibv_devinfo
    check_exit_code "IB device information" "Failed to query IB device information"

    rdma link
    check_exit_code "RDMA link information" "Failed to query RDMA links"

    if ! sku_uses_ipoib; then
        # Baremetal GB200/GB300: Verify IB devices are active and LinkUp
        ! ifconfig | grep "ib[[:digit:]]:\|ibP"
        check_exit_code "IB Links are Down" "IB Links are Brought Up unexpectedly"
    else
        ifconfig | grep "ib[[:digit:]]:\|ibP"
        check_exit_code "IB device is configured" "IB device not configured"
    fi

    #verify hostname -i returns IP address only
    hostname -i | grep -E "^([[:digit:]]{1,3}[\.]){3}[[:digit:]]{1,3}$"
    check_exit_code "Hostname -i returns IP address" "Hostname -i does not return IP address"
}

function verify_hpcx_installation {
    # verify mpi installations and their modulefiles
    module avail

    check_exists "${MODULE_FILES_ROOT}/mpi/hpcx"

    # UCX SKUs: use UCX RC transport. Non-UCX SKUs: no args needed (built with libfabric, auto-selects OFI).
    local mpi_args=""
    if sku_uses_ucx; then
        mpi_args="-x UCX_TLS=rc"
    fi
    
    module load mpi/hpcx
    if [[ "$DISTRIBUTION" == "ubuntu26.04" ]]; then
        ompi_info --version | grep -qE '^Open MPI v5\.'
        check_exit_code "HPC-X uses Open MPI 5" "HPC-X did not report Open MPI 5"

        pkg-config --atleast-version=5 pmix
        check_exit_code "HPC-X uses PMIx 5" "HPC-X did not provide PMIx 5"
    fi
    mpirun -np 2 --map-by ppr:2:node ${mpi_args} ${HPCX_OSU_DIR}/osu_latency
    check_exit_code "HPC-X" "Failed to run HPC-X"
    module unload mpi/hpcx

    check_exists "${MODULE_FILES_ROOT}/mpi/hpcx-pmix"

    module load mpi/hpcx-pmix
    mpirun -np 2 --map-by ppr:2:node ${mpi_args} ${HPCX_OSU_DIR}/osu_latency
    check_exit_code "HPC-X with PMIx" "Failed to run HPC-X with PMIx"
    module unload mpi/hpcx-pmix
    module purge
}

function verify_mvapich2_installation {
    check_exists "${MODULE_FILES_ROOT}/mpi/mvapich"

    module load mpi/mvapich
    local mvapich_omb_path=${MPI_HOME}/libexec/osu-micro-benchmarks/mpi/pt2pt
    if sku_uses_ucx; then
        # UCX transport: MV2_FORCE_HCA_TYPE=22 explicitly selects EDR
        mpiexec -np 2 -ppn 2 -env MV2_USE_SHARED_MEM=0 -env MV2_FORCE_HCA_TYPE=22 ${mvapich_omb_path}/osu_latency
    else
        mpiexec -np 2 -ppn 2 ${mvapich_omb_path}/osu_latency
    fi
    check_exit_code "MVAPICH ${VERSION_MVAPICH}" "Failed to run MVAPICH"
    module unload mpi/mvapich
}

function verify_impi_2021_installation {
    check_exists "${MODULE_FILES_ROOT}/mpi/impi-2021"

    module load mpi/impi-2021
    mpiexec -np 2 -ppn 2 -env I_MPI_SHM=0 ${MPI_BIN}/IMB-MPI1 pingpong
    check_exit_code "Intel MPI 2021 ${VERSION_IMPI}" "Failed to run Intel MPI 2021"
    module unload mpi/impi-2021
}

function verify_ompi_installation {
    check_exists "${MODULE_FILES_ROOT}/mpi/openmpi"
    check_exists "/opt/openmpi-${VERSION_OMPI}"
    check_exit_code "Open MPI ${VERSION_OMPI}" "Failed to run Open MPI"
}

function verify_nvidia_driver_installation {
    local expected_gpu_count gpu_count gpu_list

    # Verify NVIDIA Driver installation
    nvidia_driver_cuda_version=$(nvidia-smi --version | tail -n 1 | awk -F':' '{print $2}' | tr -d "[:space:]")
    check_exit_code "NVIDIA Driver ${VERSION_NVIDIA}" "Failed to run NVIDIA SMI"

    gpu_list=$(nvidia-smi -L)
    check_exit_code "NVIDIA GPU list" "Failed to list NVIDIA GPUs"
    printf '%s\n' "${gpu_list}"

    gpu_count=$(grep -c '^GPU ' <<< "${gpu_list}")
    [[ "${gpu_count}" -gt 0 ]]
    check_exit_code "NVIDIA GPUs detected" "No NVIDIA GPUs found"

    expected_gpu_count=
    case "${VMSIZE,,}" in
        standard_nc6*_v3|standard_nc24ads_a100_v4|standard_nc40ads_h100_v5) expected_gpu_count=1 ;;
        standard_nc12*_v3|standard_nc48ads_a100_v4|standard_nc80adis_h100_v5) expected_gpu_count=2 ;;
        standard_nc24*_v3|standard_nc96ads_a100_v4) expected_gpu_count=4 ;;
        standard_nd40rs_v2|standard_nd96*v4|standard_nd96is*_h[12]00_v5) expected_gpu_count=8 ;;
    esac
    if is_nvlink_rackscale_family; then
        expected_gpu_count=4
    fi
    if [[ -n "${expected_gpu_count}" ]]; then
        [[ "${gpu_count}" -eq "${expected_gpu_count}" ]]
        check_exit_code "NVIDIA GPU count (${expected_gpu_count})" \
            "Expected ${expected_gpu_count} NVIDIA GPUs, found ${gpu_count}"
    else
        echo "[SKIP] : Exact NVIDIA GPU count is unknown for ${VMSIZE}; found ${gpu_count}"
    fi

    nvidia-smi \
        --query-gpu=index,pci.bus_id,uuid,memory.total,ecc.errors.uncorrected.volatile.total \
        --format=csv
    check_exit_code "NVIDIA GPU identity and ECC query" "Failed to query NVIDIA GPU identity/ECC data"

    nvidia-smi -q -d ECC,PAGE_RETIREMENT,ROW_REMAPPER
    check_exit_code "NVIDIA GPU health details" "Failed to query NVIDIA ECC/page-retirement/row-remapper data"
    
    # Verify if NVIDIA peer memory module is inserted on SKUs with IB
    # Any of the MRC bring up doesn't require nvidia_peermem
    if [[ "$(sku_network_mode)" == "standard_ib" ]]; then
        lsmod | grep nvidia_peermem
        check_exit_code "NVIDIA Peer memory module is inserted" "NVIDIA Peer memory module is not inserted!"
    fi

    if is_nvlink_rackscale_family; then
        # Verify if NVIDIA driver CDMM mode is enabled
        cat /proc/driver/nvidia/params | grep -q  "CoherentGPUMemoryMode: \"driver\""
        check_exit_code "NVIDIA CDMM mode is enabled" "NVIDIA CDMM mode is not enabled!"
    fi
}

function verify_hyperv_devices {
    if [[ "${TARGET_NODE_TYPE:-azure_vm_regular}" != azure_vm_* ]]; then
        echo "[SKIP] : Hyper-V KVP validation only applies to Azure VM images"
        return
    fi

    local kvp_package kvp_service expected_rule

    ls -l /dev/vmbus /sys/bus/vmbus/devices /sys/class/ptp
    check_exit_code "Hyper-V device paths" "Failed to list VMBus/PTP device paths"

    test -e /dev/vmbus/hv_kvp
    check_exit_code "Hyper-V KVP device" "/dev/vmbus/hv_kvp is missing"

    if [[ "${DISTRIBUTION}" == ubuntu* ]]; then
        kvp_package=linux-cloud-tools-common
        kvp_service=hv-kvp-daemon.service
        dpkg-query -W -f='${Status}\n' "${kvp_package}" | grep -qx 'install ok installed'
    else
        kvp_package=hypervkvpd
        kvp_service=hypervkvpd.service
        rpm -q "${kvp_package}" >/dev/null
    fi
    check_exit_code "Hyper-V KVP package ${kvp_package}" "${kvp_package} is not installed"

    expected_rule="SUBSYSTEM==\"misc\", KERNEL==\"vmbus!hv_kvp\", TAG+=\"systemd\", ENV{SYSTEMD_WANTS}+=\"${kvp_service}\""
    grep -Fxq "${expected_rule}" /etc/udev/rules.d/99-hyperv-kvp.rules
    check_exit_code "Hyper-V KVP udev rule" "The KVP udev rule does not request ${kvp_service}"

    systemctl is-active --quiet "${kvp_service}"
    check_exit_code "Hyper-V KVP daemon ${kvp_service}" "${kvp_service} is not active"
}

function verify_cuda_installation {
    nvidia_driver_cuda_version=$(nvidia-smi --version | tail -n 1 | awk -F':' '{print $2}' | tr -d "[:space:]")
    # Verify if CUDA is installed
    # re-enable this after testing
    # nvcc --version
    # check_exit_code "CUDA Driver ${VERSION_CUDA}" "CUDA not installed"
    check_exists "/usr/local/cuda/"
    cuda_runtime=$(echo ${VERSION_CUDA} | cut -d'.' -f1,2) 
    # Check that the CUDA runtime version isn't newer than the driver CUDA version.
    # Having a newer CUDA runtime breaks programs compiled to PTX with the cuda toolkit, such as gpu-burn
    if [[ $(ver ${cuda_runtime}) -le $(ver ${nvidia_driver_cuda_version})  ]]; then
        echo "[OK] : CUDA runtime version ${VERSION_CUDA} is compatible with the driver CUDA version ${nvidia_driver_cuda_version}"
    else
        echo "*** Error - CUDA runtime version ${VERSION_CUDA} is newer than the driver CUDA version ${nvidia_driver_cuda_version}"
        exit -1
    fi

    # Verify the compilation of CUDA samples
    if _is_vr200_sku; then
        (
            local sample_workdir
            sample_workdir=$(mktemp -d) || exit "$?"
            trap 'rm -rf -- "$sample_workdir"' EXIT
            # The sample finds data and writes results relative to its working directory.
            cp /usr/local/cuda/samples/{test,ref_00,ref_09}.ppm "$sample_workdir/" || exit "$?"
            cd "$sample_workdir" || exit "$?"
            /usr/local/cuda/samples/segmentationTreeThrust
        )
        check_exit_code "CUDA segmentationTreeThrust sample" "Failed to run segmentationTreeThrust"

        /usr/local/cuda/samples/radixSortThrust | grep -q "Test passed"
        check_exit_code "CUDA radixSortThrust sample" "Failed to run radixSortThrust"
    elif [[ -x /usr/local/cuda/samples/mergeSort ]]; then
        /usr/local/cuda/samples/mergeSort
        check_exit_code "CUDA Samples ${VERSION_CUDA}" "Failed to perform merge sort using CUDA Samples"
    else
        /usr/local/cuda/samples/0_Introduction/mergeSort/mergeSort
        check_exit_code "CUDA Samples ${VERSION_CUDA}" "Failed to perform merge sort using CUDA Samples"
    fi
}

function verify_nccl_installation {
    # Print nccl.conf if it exists
    if test -f /etc/nccl.conf; then
        cat /etc/nccl.conf
    fi

    module load mpi/hpcx

    case ${VMSIZE} in
        standard_nc24rs_v3) mpirun -np 4 \
            -x LD_LIBRARY_PATH \
            --allow-run-as-root \
            --map-by ppr:4:node \
            -mca coll_hcoll_enable 0 \
            -x UCX_TLS=tcp \
            -x CUDA_DEVICE_ORDER=PCI_BUS_ID \
            -x NCCL_SOCKET_IFNAME=eth0 \
            -x NCCL_DEBUG=WARN \
            /opt/nccl-tests/build/all_reduce_perf -b1K -f2 -g1 -e 4G
            check_exit_code "NCCL ${VERSION_NCCL}" "Failed to run NCCL all reduce perf"
            ;;
        standard_nd40rs_v2 | standard_nd96*v4 | standard_nc*ads_a100_v4) mpirun -np 8 \
            --allow-run-as-root \
            --map-by ppr:8:node \
            -x LD_LIBRARY_PATH \
            -mca coll_hcoll_enable 0 \
            -x UCX_TLS=tcp \
            -x CUDA_DEVICE_ORDER=PCI_BUS_ID \
            -x NCCL_SOCKET_IFNAME=eth0 \
            -x NCCL_DEBUG=WARN \
            -x NCCL_NET_GDR_LEVEL=5 \
            /opt/nccl-tests/build/all_reduce_perf -b1K -f2 -g1 -e 4G
            check_exit_code "NCCL ${VERSION_NCCL}" "Failed to run NCCL all reduce perf"
            ;;
        standard_nc80adis_h100_v5) mpirun -np 2 \
                --allow-run-as-root \
                --map-by ppr:2:node \
                -x LD_LIBRARY_PATH \
                -mca coll_hcoll_enable 0 \
                -x UCX_TLS=tcp \
                -x CUDA_DEVICE_ORDER=PCI_BUS_ID \
                -x NCCL_SOCKET_IFNAME=eth0 \
                -x NCCL_DEBUG=WARN \
                -x NCCL_NET_GDR_LEVEL=5 \
                /opt/nccl-tests/build/all_reduce_perf -b1K -f2 -g1 -e 4G
                check_exit_code "NCCL ${VERSION_NCCL}" "Failed to run NCCL all reduce perf"
                ;;
        *) ;;
    esac

    if _is_vr200_sku; then
        mpirun -np 4 \
            --allow-run-as-root \
            --map-by ppr:4:node \
            -x LD_LIBRARY_PATH \
            -mca coll_hcoll_enable 0 \
            -x UCX_TLS=rc \
            -x UCX_IB_GID_INDEX=0 \
            -x NCCL_IB_HCA="mlx5_ib0::0:0,mlx5_ib1::1:0,mlx5_ib2::0:1,mlx5_ib3::1:1,mlx5_ib4::0:2,mlx5_ib5::1:2,mlx5_ib6::0:3,mlx5_ib7::1:3" \
            -x CUDA_DEVICE_ORDER=PCI_BUS_ID \
            -x NCCL_SOCKET_IFNAME=eth0 \
            -x NCCL_DEBUG=WARN \
            -x NCCL_NET_GDR_LEVEL=5 \
            /opt/nccl-tests/build/all_reduce_perf -b 1K -f 2 -g 1 -e 4G
            check_exit_code "NCCL ${VERSION_NCCL}" "Failed to run NCCL all reduce perf"
    elif is_nvlink_rackscale_family; then
        mpirun -np 4 \
            --allow-run-as-root \
            --map-by ppr:4:node \
            -x LD_LIBRARY_PATH \
            -mca coll_hcoll_enable 0 \
            -x UCX_TLS=rc \
            -x UCX_IB_GID_INDEX=0 \
            -x CUDA_DEVICE_ORDER=PCI_BUS_ID \
            -x NCCL_SOCKET_IFNAME=eth0 \
            -x NCCL_DEBUG=WARN \
            -x NCCL_NET_GDR_LEVEL=5 \
            /opt/nccl-tests/build/all_reduce_perf -b1K -f2 -g1 -e 4G
            check_exit_code "NCCL ${VERSION_NCCL}" "Failed to run NCCL all reduce perf"
    fi

    case ${VMSIZE} in
        standard_nc*_rtxpro6000bse_v6)
            local ncv6_gpu_count
            ncv6_gpu_count=$(nvidia-smi -L | grep -c "^GPU")
            mpirun -np ${ncv6_gpu_count} \
            --allow-run-as-root \
            --map-by ppr:${ncv6_gpu_count}:node \
            -x LD_LIBRARY_PATH \
            -x CUDA_DEVICE_ORDER=PCI_BUS_ID \
            -x NCCL_SOCKET_IFNAME=eth0 \
            -x NCCL_DEBUG=WARN \
            /opt/nccl-tests/build/all_reduce_perf -b1K -f2 -g1 -e 4G
            check_exit_code "NCCL ${VERSION_NCCL}" "Failed to run NCCL all reduce perf"
            ;;
        *) ;;
    esac
    
    module unload mpi/hpcx
}

function verify_nvshmem_installation {
    (
        set -euo pipefail

        [[ -n "${VERSION_NVSHMEM:-}" && "${VERSION_NVSHMEM}" != null ]]
        source /etc/profile.d/nvshmem.sh
        module load mpi/hpcx

        local nvshmem_version sample_output sample_status=0
        nvshmem_version=$("${NVSHMEM_HOME}/bin/nvshmem-info" -n)
        printf '%s\n' "${nvshmem_version}"
        grep -Fxq "NVSHMEM v${VERSION_NVSHMEM}" <<< "${nvshmem_version}"
        [[ -s "${NVSHMEM_HOME}/include/nvshmem.h" ]]
        [[ -s "${NVSHMEM_HOME}/include/nvshmemx.h" ]]
        [[ -s "${NVSHMEM_HOME}/lib/libnvshmem_host.so" ]]
        [[ -s "${NVSHMEM_HOME}/lib/libnvshmem_device.a" ]]

        # Use the official prebuilt example shipped in the pinned NVSHMEM archive.
        [[ -x "${NVSHMEM_HOME}/bin/examples/dev-guide-ring-mpi" ]]
        # Match VR's fixed NIC rail/plane IDs when NVSHMEM initializes NCCL.
        local -a nccl_args=(-x NCCL_DEBUG=WARN)
        if _is_vr200_sku; then
            nccl_args+=(-x NCCL_IB_HCA="mlx5_ib0::0:0,mlx5_ib1::1:0,mlx5_ib2::0:1,mlx5_ib3::1:1,mlx5_ib4::0:2,mlx5_ib5::1:2,mlx5_ib6::0:3,mlx5_ib7::1:3")
        fi
        sample_output=$(timeout --signal=TERM --kill-after=15s 120s \
            mpirun -np 4 --allow-run-as-root --map-by ppr:4:node \
            -mca coll_hcoll_enable 0 \
            -x LD_LIBRARY_PATH -x NVSHMEM_HOME -x CUDA_DEVICE_ORDER=PCI_BUS_ID \
            "${nccl_args[@]}" \
            "${NVSHMEM_HOME}/bin/examples/dev-guide-ring-mpi" 2>&1) || sample_status=$?
        printf '%s\n' "${sample_output}"
        [[ "${sample_status}" -eq 0 ]]

        # The example only prints results. Require one correct result per PE.
        awk '
            /^[0-9]+: received message -?[0-9]+$/ {
                pe = $1 + 0
                if (pe >= 4 || $4 != (pe + 3) % 4 || seen[pe]++) exit 1
                count++
            }
            END { if (count != 4) exit 1 }
        ' <<< "${sample_output}"
    )
    check_exit_code "NVSHMEM ${VERSION_NVSHMEM:-unknown} GPU ring sample" \
        "NVSHMEM version, library loading, or official GPU ring example failed"
}

function verify_rocm_installation {
    # Verify AMD GPU Driver installation
    # Verify if ROCM is installed
    check_exists "/opt/rocm/"

    local rocm_prefix=/opt/rocm
    if [[ "$DISTRIBUTION" == "ubuntu26.04" ]]; then
        rocm_prefix=/opt/rocm/core
    fi
    amd_rocm_version=$(cat "$rocm_prefix/.info/version")
    check_exit_code "AMD ROCM version ${amd_rocm_version} found" "AMD ROCM not found"

    # Verify if AMD GPU driver exists
    amd_driver_version=$(modinfo amdgpu | grep "^version" | cut -d ":" -f 2 | tr -d '[:blank:]')
    check_exit_code "AMD GPU driver ${amd_driver_version} found" "AMD GPU driver not found"
}

function verify_rccl_installation {

    module load mpi/hpcx

    amdgpumod=$(lsmod | grep "^amdgpu")
    check_exit_code "amdgpu driver is loaded" "No amdgpu driver"

    case ${VMSIZE} in
        standard_nd96isr_mi300x_v5) timeout 600 mpirun -np 8 \
            --allow-run-as-root \
            --map-by ppr:8:node \
            -x LD_LIBRARY_PATH=/opt/rccl/lib:$LD_LIBRARY_PATH \
            -x CUDA_DEVICE_ORDER=PCI_BUS_ID \
            -x NCCL_SOCKET_IFNAME=eth0 \
            -x NCCL_DEBUG=WARN \
            /opt/rccl-tests/all_reduce_perf -b1K -f2 -g1 -e 4G;;
        *) ;;
    esac
    check_exit_code "RCCL ${VERSION_RCCL}" "Failed to run RCCL all reduce perf"

    module unload mpi/hpcx
}

# Validate /etc/dnf/dnf.conf is well-formed. Build-time only (call sites
# should gate on validation_mode).
#
# Motivation: the legacy `sed -i "$ s/$/ PKG/" /etc/dnf/dnf.conf` pattern
# appended package globs onto the last line of dnf.conf (e.g.
# `skip_if_unavailable=False`), which dnf
# treats as an `Invalid configuration value` *warning* and silently
# disables the pin -- letting `dnf update` upgrade nvidia-fabricmanager
# out of sync with the driver. This check fails the build if dnf can't
# parse its own config.
function verify_dnf_conf {
    # Only RHEL-family + azurelinux use /etc/dnf/dnf.conf; Ubuntu uses apt.
    case "${ID}" in
        almalinux|rocky|rhel|azurelinux) ;;
        *) return 0 ;;
    esac

    local conf=/etc/dnf/dnf.conf
    check_exists "${conf}"

    # dnf must accept the config without `Invalid configuration value`
    # warnings. Use `-C` so we don't refresh metadata; we only care
    # whether dnf can parse the config file.
    local dnf_out
    dnf_out=$(sudo dnf -C --quiet repolist 2>&1 || true)
    if grep -qi 'invalid configuration value' <<< "${dnf_out}"; then
        echo "*** verify_dnf_conf: Error - dnf rejects ${conf}:" >&2
        grep -i 'invalid configuration' <<< "${dnf_out}" >&2
        echo "--- ${conf} ---" >&2
        cat "${conf}" >&2
        exit_on_error
        return 0
    fi

    echo "[OK] : ${conf} parses cleanly"
}

function verify_systemd_unit_syntax {
    local systemd_analyze
    systemd_analyze=$(find_system_command systemd-analyze) || return 0

    (
        local units=()
        local delta_units

        shopt -s globstar nullglob
        set -o pipefail
        cd /etc/systemd/system || exit "$?"

        units=(./**/*.{service,timer,socket,path,mount})

        delta_units=$(
            LC_ALL=C SYSTEMD_COLORS=0 systemd-delta \
                --no-pager --type=extended . | \
                awk '$1 == "[EXTENDED]" && $2 ~ /\.(service|timer|socket|path|mount)$/ {
                    print $2
                }'
        ) || exit "$?"

        if [[ -n $delta_units ]]; then
            mapfile -t -O "${#units[@]}" units <<< "$delta_units"
        fi

        # Azure Linux cloud-init units are distro-owned and may reference
        # components that are unavailable while the image is being built.
        # Exclude only the standard cloud-init unit family; continue to verify
        # all other generated and extended units.
        # MDE is build-time only (purged by clear_history.sh) and its binaries are root-only.
        local filtered_units=()
        local unit unit_name
        for unit in "${units[@]}"; do
            # Units masked with /dev/null have no configuration to verify.
            if [[ "$unit" -ef /dev/null ]]; then
                continue
            fi
            unit_name=${unit##*/}
            case "${unit_name}" in
                mdatp*.service|mde_netfilter*.service|mde_netfilter*.socket) continue ;;
            esac
            if [[ "${ID}" == "azurelinux" ]]; then
                case "${unit_name}" in
                    cloud-config.service|cloud-final.service|cloud-init*.service|cloud-init*.socket) continue ;;
                esac
            fi
            filtered_units+=("${unit}")
        done
        units=("${filtered_units[@]}")

        if (( ${#units[@]} > 0 )); then
            local verify_args=(verify --man=no)
            if "${systemd_analyze}" --help | grep -F -- '--recursive-errors' >/dev/null; then
                verify_args+=(--recursive-errors=no)
            fi
            local output exit_code
            output=$(run_with_sudo_if_needed "${systemd_analyze}" "${verify_args[@]}" "${units[@]}" 2>&1)
            exit_code=$?
            # Only tolerate EL resource-control deprecations when no other diagnostic was emitted.
            if [[ $exit_code == 1 && -n $output ]]; then
                case "${ID}" in
                    almalinux|rocky|rhel)
                        if awk '
                            /:[0-9]+: Unit uses CPUShares=; please use CPUWeight= instead\. Support for CPUShares= will be removed soon\.$/ { next }
                            /:[0-9]+: Unit uses MemoryLimit=; please use MemoryMax= instead\. Support for MemoryLimit= will be removed soon\.$/ { next }
                            { exit 1 }
                        ' <<< "$output"; then
                            echo "$output" >&2
                            exit_code=0
                        fi
                        ;;
                esac
            fi
            report_check_result "${FUNCNAME[0]}" "$exit_code" "systemd generated unit syntax" \
                "systemd-analyze verify failed for generated or runtime units" \
                "$output"
        fi
    ) || exit_on_error
}

function verify_udev_rule_syntax {
    local udevadm_cmd
    udevadm_cmd=$(find_system_command udevadm) || return 0

    if "${udevadm_cmd}" --help 2>&1 | grep -qw verify; then
        if "${udevadm_cmd}" verify --help 2>&1 | grep -q -- '--no-style'; then
            run_command_and_check_exit_code "udev rules syntax" \
                "udevadm verify failed" \
                run_with_sudo_if_needed "${udevadm_cmd}" verify --no-style
        else
            run_command_and_check_exit_code "udev rules syntax" \
                "udevadm verify failed" \
                run_with_sudo_if_needed "${udevadm_cmd}" verify
        fi
    else
        run_command_and_check_exit_code "udev rules reload" \
            "udevadm could not reload rules" \
            run_with_sudo_if_needed "${udevadm_cmd}" control --reload-rules
    fi
}

function verify_modprobe_config_syntax {
    local modprobe_cmd
    modprobe_cmd=$(find_system_command modprobe) || return 0

    run_command_and_check_exit_code "modprobe configuration parses" \
        "modprobe could not parse its configuration" \
        "${modprobe_cmd}" --showconfig
}

function verify_network_manager_config_syntax {
    local network_manager_cmd
    network_manager_cmd=$(find_system_command NetworkManager) || return 0
    [[ -f /etc/NetworkManager/NetworkManager.conf ]] || return 0

    run_command_and_check_exit_code "NetworkManager configuration parses" \
        "NetworkManager could not parse its configuration" \
        run_with_sudo_if_needed "${network_manager_cmd}" --print-config
}

function verify_netplan_config_syntax {
    local netplan_cmd
    netplan_cmd=$(find_system_command netplan) || return 0

    run_command_and_check_exit_code "netplan configuration generates" \
        "netplan generate failed" \
        run_with_sudo_if_needed "${netplan_cmd}" generate --debug
}

function verify_cloud_init_config_syntax {
    compgen -G "/etc/cloud/cloud.cfg.d/*.cfg" >/dev/null || return 0
    command -v python3 >/dev/null 2>&1 || return 0

    local output
    if output=$(python3 - <<'PY' 2>&1
import glob
import sys

try:
    import yaml
except Exception as exc:
    print(f"PyYAML is unavailable: {exc}", file=sys.stderr)
    sys.exit(1)

for path in sorted(glob.glob("/etc/cloud/cloud.cfg.d/*.cfg")):
    with open(path, encoding="utf-8") as handle:
        yaml.safe_load(handle)
PY
    ); then
        echo "[OK] : cloud-init cfg fragments parse as YAML"
    else
        echo "*** ${FUNCNAME[0]}: Error - cloud-init cfg fragments failed YAML parsing!" >&2
        echo "${output}" >&2
        exit_on_error
    fi
}

function verify_systemd_networkd_config_syntax {
    local systemd_analyze
    systemd_analyze=$(find_system_command systemd-analyze) || return 0
    [[ -f /etc/systemd/networkd.conf ]] || return 0
    "${systemd_analyze}" --help 2>&1 | grep -qw cat-config || return 0

    run_command_and_check_exit_code "systemd-networkd configuration parses" \
        "systemd-analyze cat-config failed for networkd.conf" \
        run_with_sudo_if_needed "${systemd_analyze}" cat-config systemd/networkd.conf
}

function verify_generated_system_config_syntax {
    verify_systemd_unit_syntax
    verify_udev_rule_syntax
    verify_modprobe_config_syntax
    verify_network_manager_config_syntax
    verify_netplan_config_syntax
    verify_cloud_init_config_syntax
    verify_systemd_networkd_config_syntax
}

function verify_package_updates {
    case ${ID} in
        ubuntu)
            # TODO: re-enable upgrade count check after pinning
            # num_upgradable=$(sudo apt -s upgrade 2>/dev/null | grep -oP '^\K[0-9]+(?= upgraded,)')
            # [[ "$num_upgradable" -eq 0 ]]
            if [[ "${VERSION_ID}" != "22.04" ]]; then
                sudo apt -s upgrade 2> /dev/null
            fi
            true
            ;;   
        azurelinux) true;;
        *)
            sudo dnf -y makecache 
            sudo dnf check-update -y --refresh;;
    esac
    check_exit_code "No stale packages" "Stale packages found!"
}

function verify_azcopy_installation {
    sudo azcopy --version
    check_exit_code "azcopy ${VERSION_AZCOPY}" "Failed to install azcopy"
}

function verify_mkl_installation {
    check_exists "/opt/intel/oneapi/mkl/${VERSION_INTEL_ONE_MKL:0:6}/"
    check_exit_code "Intel Oneapi MKL ${VERSION_INTEL_ONE_MKL}" "Intel Oneapi MKL installation not found!"
}

function verify_diagnostics_installation {
    local diag_dir="${HPC_ENV}/diagnostics" python
    check_exists "${diag_dir}/azhpc-diagnostics.sh"
    check_exists "${diag_dir}/azhpc-collect-lib.sh"
    check_exists "${diag_dir}/azhpc-diagnostics-facts.py"
    check_exists "${diag_dir}/azhpc-diagnostics-analyze.py"
    check_exists /usr/sbin/dmidecode
    # Structuring and analysis need Python 3 (platform-python on EL8 images without python3)
    python=$(command -v python3 || echo /usr/libexec/platform-python)
    [[ "$("${python}" "${diag_dir}/azhpc-diagnostics-facts.py" sku-hardware --field gpu_vendor Standard_ND96asr_v4)" == nvidia ]]
    check_exit_code "azhpc-diagnostics Python scripts run with ${python}" "azhpc-diagnostics Python scripts don't run with ${python}"
}

# Internal/ external installation of GCC
function verify_gcc_installation {
    gcc --version
    check_exit_code "GCC is installed" "GCC doesn't exist!"
}

function verify_aocl_installation {
    # verify AMD modulefiles
    check_exists "${MODULE_FILES_ROOT}/amd/aocl"
    check_exists "/opt/amd/MT/lib/"
    check_exists "/opt/amd/MT/include/"
    check_exists "/opt/amd/ST/lib/"
    check_exists "/opt/amd/ST/include/"
    check_exists "/opt/amd/lib/"
    check_exists "/opt/amd/include/"

    readlink -f /opt/amd/lib | grep -q "^/opt/amd/MT/lib"
    check_exit_code "AOCL default library path uses MT" "AOCL default library path does not use MT"
    readlink -f /opt/amd/include | grep -q "^/opt/amd/MT/include"
    check_exit_code "AOCL default include path uses MT" "AOCL default include path does not use MT"
}

function verify_aocc_installation {
    # verify AMD compiler installation
    check_exists "/opt/amd/aocc-compiler-${VERSION_AOCC}/"
}

function verify_docker_installation {
    sudo docker pull hello-world
    sudo docker run hello-world
    check_exit_code "Docker ${VERSION_DOCKER}" "Problem with Docker!"
    sudo docker rm $(sudo docker ps -aq)
    sudo docker rmi hello-world
}

function verify_ib_modules_and_devices {
    if ! systemctl is-active openibd > /dev/null 2>&1; then
        echo "*** openibd service is not active!" >&2
        systemctl status --no-pager openibd >&2
        exit_on_error
    else
        echo "[OK] : openibd service is active"
    fi

    # Check if all key IB modules are inserted.
    # ib_ipoib is not loaded on baremetal nodes (IPoIB is not used).
    local ib_modules
    if ! sku_uses_ipoib; then
        ib_modules=("ib_uverbs" "ib_umad" "ib_cm" "ib_core")
    else
        ib_modules=("ib_uverbs" "ib_umad" "ib_ipoib" "ib_cm" "ib_core")
    fi
    for module in "${ib_modules[@]}"; do
        lsmod | grep "^${module}"
        check_exit_code "${module} module is inserted" "${module} module not inserted!"
    done

    # Check if ib devices are listed
    if ! sku_uses_ipoib; then
        ! (ip addr | grep ib)
        check_exit_code "IPoIB not present as expected" "IPoIB unexpectedly present!"
    else
        ip addr | grep ib
        check_exit_code "IPoIB is working" "IPoIB is not working!"
    fi
}

function verify_lustre_installation {
    # Verify both halves of a usable Lustre client: the userspace utilities and
    # the kernel module for the running kernel (modinfo catches a silently-failed
    # DKMS build, where the package installs but no module is built).
    command -v lctl > /dev/null 2>&1
    check_exit_code "Lustre userspace client (lctl) is present" "Lustre userspace client (lctl) not found!"

    if modinfo lustre > /dev/null 2>&1; then
        echo "[OK] : Lustre client kernel module (lustre.ko) is present"
    else
        echo "*** verify_lustre_installation: Error - no loadable Lustre client kernel module (lustre.ko) for running kernel $(uname -r); DKMS build likely failed (dkms status shows it 'added', not 'installed' for this kernel)" >&2
        exit_on_error
    fi
}

function verify_gdrcopy_installation {
    # Verify GDRCopy package installation
    gdrcopy_sanity
    check_exit_code "GDRCopy Installed" "GDRCopy not installed!"
}

function verify_pssh_installation {
    # Verify PSSH package installation
    case ${ID} in
        ubuntu) dpkg -l | grep pssh;;
        almalinux|rocky|rhel) dnf list installed | grep pssh;;
        azurelinux) sudo dnf list installed | grep pssh;;
        * ) ;;
    esac
    check_exit_code "PSSH Installed" "PSSH not installed!"
}

function verify_aznfs_installation {
    # verify AZNFS Mount Helper installation
    check_exists "/opt/microsoft/aznfs/"
}

function verify_dcgm_installation {
    # Verify DCGM package installation
    case ${ID} in
        ubuntu) dpkg -l | grep datacenter-gpu-manager;;
        almalinux|rocky|rhel) dnf list installed | grep datacenter-gpu-manager;;
        azurelinux) sudo dnf list installed | grep datacenter-gpu-manager;;
        * ) ;;
    esac
    check_exit_code "DCGM Installed" "DCGM not installed!"

    # Check if the NVIDIA DCGM service is active
    systemctl is-active --quiet nvidia-dcgm
    check_exit_code "NVIDIA DCGM service is active" "NVIDIA DCGM service is inactive/dead!"

    dcgmi discovery -l
    check_exit_code "NVIDIA DCGM GPU discovery" "DCGM failed to discover NVIDIA GPUs!"
}

function verify_sku_customization_service {
    # Check if the SKU customization service is active
    # Note: bash =~ is ERE, so use regex instead of glob patterns for matching
    local valid_sizes="standard_nc.*ads_a100_v4|standard_nd96.*v4|standard_nd40rs_v2|standard_hb176.*v4|standard_nd96is.*_h[12]00_v5|standard_nd128is.*_gb[2-3]00_v6|standard_nd168isr_vr_nvl72_v7|standard_nc.*_rtxpro6000bse_v6"
    if [[ "${VMSIZE}" =~ ^($valid_sizes)$ ]]
    then
        systemctl is-active --quiet sku-customizations
        check_exit_code "SKU Customization is active" "SKU Customization is inactive/dead!"
    fi
}

function verify_nvidia_fabricmanager_service {
    # Check if the NVIDIA Fabricmanager service is active
    if sku_has_nvswitch
    then
        systemctl is-active --quiet nvidia-fabricmanager
        check_exit_code "NVIDIA Fabricmanager is active" "NVIDIA Fabricmanager is inactive/dead!"
    fi
}

function verify_sunrpc_tcp_settings_service {
    # Check if the sunrpc TCP settings service is active
    systemctl is-active --quiet sunrpc_tcp_settings
    check_exit_code "sunrpc TCP settings service is active" "sunrpc TCP settings service is inactive/dead!"
}

function verify_azure_persistent_rdma_naming_service {
    systemctl is-enabled --quiet azure_persistent_rdma_naming.service
    check_exit_code "Azure persistent RDMA naming service is enabled" "Azure persistent RDMA naming service is not enabled!"

    systemctl is-active --quiet azure_persistent_rdma_naming.timer
    check_exit_code "Azure persistent RDMA naming timer is active" "Azure persistent RDMA naming timer is inactive/dead!"
}

function verify_nvbandwidth_setup {
    # Verify nvbandwidth setup
    # Nvbandwith is compiled in mulitple node, so we need to load mpi/hpcx module to run it
    # See https://github.com/NVIDIA/nvbandwidth#multinode-benchmarks
    module load mpi/hpcx
    /opt/nvidia/nvbandwidth/nvbandwidth
    check_exit_code "NV Bandwidth Installed!" "Issue with NV Bandwidth installation!"
    module unload mpi/hpcx
}

function verify_nvloom_setup {
    # Verify nvloom setup
    module load mpi/hpcx
    gpu_num=$(nvidia-smi -L | wc -l) 
    mpirun -np $gpu_num /opt/nvidia/nvloom/nvloom_cli -s gpu-to-rack
    check_exit_code "NV Loom Installed!" "Issue with NV Loom installation!"
    module unload mpi/hpcx
}

function verify_nvlink_setup {
    # Skip NVLink checks on SKUs without NVLink
    if ! has_nvlink; then return; fi

    # Verify nvlink setup
    nvidia-smi nvlink --status
    check_exit_code "NVLINK Reports Healthy" "Unhealthy NVLINK setup!"

    if is_nvlink_rackscale_family; then
        nvidia_smi_output=$(nvidia-smi -q | grep 'Fabric' -A 4)
        echo "$nvidia_smi_output"

        # Validate each GPU's Fabric block: State=Completed, Status=Success,
        # non-zero CliqueId, and valid (non-zero) ClusterUUID.
        # Previously only checked for literal "N/A", which missed failure modes
        # like "Status : Insufficient Resources" with CliqueId 0.
        if [[ -z "$nvidia_smi_output" ]]; then
            echo "*** Error - Failed to retrieve Fabric information or no Fabric data found"
            exit -1
        fi

        local fabric_errors=0
        local gpu_idx=0

        while IFS= read -r -d '' block; do
            local state status clique_id cluster_uuid
            state=$(echo "$block" | grep 'State' | awk -F: '{gsub(/^[ \t]+|[ \t]+$/, "", $2); print $2}')
            status=$(echo "$block" | grep 'Status' | awk -F: '{gsub(/^[ \t]+|[ \t]+$/, "", $2); print $2}')
            clique_id=$(echo "$block" | grep 'CliqueId' | awk -F: '{gsub(/^[ \t]+|[ \t]+$/, "", $2); print $2}')
            cluster_uuid=$(echo "$block" | grep 'ClusterUUID' | awk -F: '{gsub(/^[ \t]+|[ \t]+$/, "", $2); print $2}')

            if [[ "$state" != "Completed" ]]; then
                echo "*** Error - GPU $gpu_idx: Fabric State='$state' (expected 'Completed')"
                ((fabric_errors++)) || true
            fi
            if [[ "$status" != "Success" ]]; then
                echo "*** Error - GPU $gpu_idx: Fabric Status='$status' (expected 'Success')"
                ((fabric_errors++)) || true
            fi
            if [[ "$clique_id" == "0" ]] || [[ -z "$clique_id" ]]; then
                echo "*** Error - GPU $gpu_idx: Fabric CliqueId='$clique_id' (expected non-zero)"
                ((fabric_errors++)) || true
            fi
            if [[ -z "$cluster_uuid" ]] || [[ "$cluster_uuid" == "00000000-0000-0000-0000-000000000000" ]]; then
                echo "*** Error - GPU $gpu_idx: Fabric ClusterUUID='$cluster_uuid' (expected valid non-zero UUID)"
                ((fabric_errors++)) || true
            fi
            ((gpu_idx++)) || true
        done < <(echo "$nvidia_smi_output" | awk '/^[[:space:]]*Fabric[[:space:]]*$/{found=1; block=""; next} found{block=block $0 "\n"; if(/ClusterUUID/){printf "%s\0", block; found=0; block=""}}')

        if [[ "$gpu_idx" -eq 0 ]]; then
            echo "*** Error - No Fabric blocks parsed from nvidia-smi output"
            exit -1
        fi

        if [[ "$fabric_errors" -gt 0 ]]; then
            echo "*** Error - Unhealthy NVLINK Fabric setup!! ($fabric_errors issues found)"
            exit -1
        else
            echo "[OK] : NVLINK Fabric setup is healthy (all GPUs: State=Completed, Status=Success)"
        fi
    fi
}

function verify_nvidia_imex_service {
    check_exists /usr/lib/systemd/system/nvidia-imex.service
    # Check if nvidia caps imex channel exists
    ls -al /dev/nvidia-caps-imex-channels/channel0
    check_exit_code "NVIDIA Caps Imex channel exists" "NVIDIA Caps Imex channel does not exist!"
}

function verify_nvidia_persistenced_service {
    # nvidia-persistenced attaches to /dev/nvidia* at startup; only meaningful
    # to verify on a VM that actually has an NVIDIA GPU attached.
    if ! command -v nvidia-smi >/dev/null 2>&1 || ! nvidia-smi -L >/dev/null 2>&1; then
        echo "[SKIP] : no NVIDIA GPU detected; skipping nvidia-persistenced service check"
        return
    fi
    systemctl is-active --quiet nvidia-persistenced.service
    check_exit_code "NVIDIA persistence daemon is active" "NVIDIA persistence daemon is inactive/dead!"
}

function verify_mpifileutils_installation {
    # Verify mpifileutils binaries exist
    check_exists "/opt/mpifileutils/bin/dbcast"
    check_exists "/opt/mpifileutils/bin/dcp"
    check_exists "/opt/mpifileutils/bin/dsync"
    # Verify it runs (requires MPI libraries)
    module load mpi/hpcx
    /opt/mpifileutils/bin/dbcast --help > /dev/null 2>&1
    check_exit_code "mpifileutils ${VERSION_MPIFILEUTILS}" "mpifileutils not working!"
    module unload mpi/hpcx
}
