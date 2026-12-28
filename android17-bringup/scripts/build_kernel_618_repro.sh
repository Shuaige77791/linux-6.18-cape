#!/usr/bin/env bash
set -euo pipefail

export ACEPRO_ROOT="${ACEPRO_ROOT:-/root/acepro-baseline}"
export ACEPRO_TOOLCHAIN="${ACEPRO_TOOLCHAIN:-/root/acepro-toolchain/clang-r547379/bin}"
export ACEPRO_KBT="${ACEPRO_KBT:-/root/acepro-toolchain/kernel-build-tools/linux_musl-x86/bin}"
export ACEPRO_KSRC="${ACEPRO_KSRC:-$ACEPRO_ROOT/kernel}"
export ACEPRO_KOUT="${ACEPRO_KOUT:-$ACEPRO_ROOT/out-gki}"
export JOBS="${JOBS:-$(nproc)}"
export PATH="$ACEPRO_TOOLCHAIN:$ACEPRO_KBT:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"

mkdir -p "$ACEPRO_KOUT"
cd "$ACEPRO_KSRC"

make O="$ACEPRO_KOUT" ARCH=arm64 LLVM=1 LLVM_IAS=1 gki_defconfig
KCONFIG_CONFIG="$ACEPRO_KOUT/.config" scripts/kconfig/merge_config.sh -m -O "$ACEPRO_KOUT" \
    "$ACEPRO_KOUT/.config" \
    arch/arm64/configs/cape-full.fragment \
    arch/arm64/configs/cape.fragment

scripts/config --file "$ACEPRO_KOUT/.config" \
    --enable SCHED_CLASS_EXT \
    --enable DEBUG_INFO_BTF \
    --enable DEBUG_INFO_BTF_MODULES \
    --enable MODULE_ALLOW_BTF_MISMATCH \
    --disable GENDWARFKSYMS \
    --module UCSI_PMIC_GLINK \
    --module NVMEM_QCOM_SPMI_SDAM \
    --module NVMEM_REBOOT_MODE \
    --module DRM_PANEL_ONEPLUS_RM692E5 --module DMABUF_HEAPS_QCOM_COMPAT --module NVMEM_SPMI_SDAM \
    --enable QTEE_SHM_BRIDGE \
    --module QCOM_SMCINVOKE_COMPAT \
    --module QSEECOM_COMPAT \
    --enable QCOM_SOCINFO \
    --module POWER_SEQUENCING_QCOM_WCN

make O="$ACEPRO_KOUT" ARCH=arm64 LLVM=1 LLVM_IAS=1 olddefconfig
make O="$ACEPRO_KOUT" ARCH=arm64 LLVM=1 LLVM_IAS=1 DTC_FLAGS=-@ -j"$JOBS" Image modules qcom/sm8450-cape.dtb
