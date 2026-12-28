#!/usr/bin/env bash
set -euo pipefail

export ACEPRO_ROOT="${ACEPRO_ROOT:-/root/acepro-baseline}"
export ACEPRO_TOOLCHAIN="${ACEPRO_TOOLCHAIN:-/root/acepro-toolchain/clang-r547379/bin}"
export ACEPRO_KSRC="${ACEPRO_KSRC:-$ACEPRO_ROOT/kernel}"
export ACEPRO_KOUT="${ACEPRO_KOUT:-$ACEPRO_ROOT/out-gki}"
export ACEPRO_BRINGUP="${ACEPRO_BRINGUP:-$ACEPRO_ROOT/bringup-merge/android17-bringup}"
export ACEPRO_OP_SRC="${ACEPRO_OP_SRC:-/opt/op_src}"
export ACEPRO_KGSL_SRC="${ACEPRO_KGSL_SRC:-/var/tmp/kgsl-6.18}"
export ACEPRO_WORK="${ACEPRO_WORK:-$ACEPRO_ROOT/build-modules}"
export ACEPRO_OUT="${ACEPRO_OUT:-$ACEPRO_ROOT/out-modules}"
export JOBS="${JOBS:-$(nproc)}"

export ACEPRO_KBT="${ACEPRO_KBT:-/root/acepro-toolchain/kernel-build-tools/linux_musl-x86/bin}"
export PATH="$ACEPRO_TOOLCHAIN:$ACEPRO_KBT:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"
MAKE_COMMON=(make -C "$ACEPRO_KSRC" O="$ACEPRO_KOUT" ARCH=arm64 LLVM=1 LLVM_IAS=1 -j"$JOBS")

rm -rf "$ACEPRO_WORK" "$ACEPRO_OUT"
mkdir -p "$ACEPRO_WORK" "$ACEPRO_OUT"

MODSRC="$ACEPRO_BRINGUP/modules"
PASS_LIST=()
FAIL_LIST=()

record_ok() { PASS_LIST+=("$1"); echo "  [OK] $1"; }
record_fail() { FAIL_LIST+=("$1"); echo "  [FAIL] $1"; }

collect_kos() {
  local dir="$1"
  local tag="$2"
  mkdir -p "$ACEPRO_OUT/$tag"
  local cnt=0
  while IFS= read -r ko; do
    cp "$ko" "$ACEPRO_OUT/$tag/"
    llvm-strip --strip-debug "$ACEPRO_OUT/$tag/$(basename "$ko")"
    cnt=$((cnt + 1))
  done < <(find "$dir" -name '*.ko' | sort)
  echo "    collected $cnt .ko -> $ACEPRO_OUT/$tag"
}

echo "=== Toolchain: $(clang --version | head -n 1) ==="
echo "=== Kernel release: $(cat "$ACEPRO_KOUT/include/config/kernel.release") ==="

# 1. Simple standalone modules
for m in wifi-ctrl-6.18 devinfo-lcd-6.18 icc-bwmon-6.18 leds-flash-6.18 nfc-6.18 qcedev-smmu-6.18 rmtfs-uio-6.18; do
  echo "=== Building $m ==="
  cp -a "$MODSRC/$m" "$ACEPRO_WORK/$m"
  if "${MAKE_COMMON[@]}" M="$ACEPRO_WORK/$m" modules; then
    collect_kos "$ACEPRO_WORK/$m" "$m"
    record_ok "$m"
  else
    record_fail "$m"
  fi
done

# 2. haptics-6.18 (needs qpnp-pbs.h)
echo "=== Building haptics-6.18 ==="
cp -a "$MODSRC/haptics-6.18" "$ACEPRO_WORK/haptics-6.18"
mkdir -p "$ACEPRO_WORK/haptics-6.18/inc/linux/qpnp"
cp "$ACEPRO_OP_SRC/kernel/include/linux/qpnp/qpnp-pbs.h" "$ACEPRO_WORK/haptics-6.18/inc/linux/qpnp/"
sed -i "s|/var/tmp/haptics_618_build/inc|$ACEPRO_WORK/haptics-6.18/inc|g" "$ACEPRO_WORK/haptics-6.18/Kbuild"
if "${MAKE_COMMON[@]}" M="$ACEPRO_WORK/haptics-6.18" modules; then
  collect_kos "$ACEPRO_WORK/haptics-6.18" "haptics-6.18"
  record_ok "haptics-6.18"
else
  record_fail "haptics-6.18"
fi

# 3. fastrpc-6.18
echo "=== Building fastrpc-6.18 ==="
cp -a "$MODSRC/fastrpc-6.18" "$ACEPRO_WORK/fastrpc-6.18"
sed -i "s|/var/tmp/adsprpc-6.18|$ACEPRO_WORK/fastrpc-6.18|g" "$ACEPRO_WORK/fastrpc-6.18/src/Kbuild"
if "${MAKE_COMMON[@]}" M="$ACEPRO_WORK/fastrpc-6.18/src" modules; then
  collect_kos "$ACEPRO_WORK/fastrpc-6.18/src" "fastrpc-6.18"
  record_ok "fastrpc-6.18"
else
  record_fail "fastrpc-6.18"
fi

# 4. sensors-6.18
echo "=== Building sensors-6.18 ==="
cp -a "$MODSRC/sensors-6.18" "$ACEPRO_WORK/sensors-6.18"
find "$ACEPRO_WORK/sensors-6.18" -name Kbuild -exec sed -i "s|/var/tmp/cape-peripherals-6.18/sensors|$ACEPRO_WORK/sensors-6.18|g" {} +
if "${MAKE_COMMON[@]}" M="$ACEPRO_WORK/sensors-6.18" modules; then
  collect_kos "$ACEPRO_WORK/sensors-6.18" "sensors-6.18"
  record_ok "sensors-6.18"
else
  record_fail "sensors-6.18"
fi

# 5. touchpanel-6.18 (must build BEFORE fingerprint-6.18)
echo "=== Building touchpanel-6.18 ==="
cp -a "$MODSRC/touchpanel-6.18" "$ACEPRO_WORK/touchpanel-6.18"
TP_DIR="$ACEPRO_WORK/touchpanel-6.18"
if "${MAKE_COMMON[@]}" M="$TP_DIR" \
  CONFIG_TOUCHPANEL_OPLUS=m \
  CONFIG_TOUCHPANEL_NOTIFY=m \
  CONFIG_TOUCHPANEL_SYNAPTICS=m \
  CONFIG_TOUCHPANEL_SYNAPTICS_TCM_S3910=m \
  EXTRA_CFLAGS="-DCONFIG_TOUCHPANEL_OPLUS=1 -DCONFIG_TOUCHPANEL_NOTIFY=1 -DCONFIG_TOUCHPANEL_SYNAPTICS=1 -DCONFIG_TOUCHPANEL_SYNAPTICS_TCM_S3910=1 -I$TP_DIR -include $TP_DIR/tp_618_compat.h -Wno-error -Wno-missing-prototypes -Wno-unused-function -Wno-unused-variable -Wno-implicit-fallthrough -Wno-format" \
  modules; then
  collect_kos "$TP_DIR" "touchpanel-6.18"
  record_ok "touchpanel-6.18"
else
  record_fail "touchpanel-6.18"
fi

# 6. fingerprint-6.18 (links against touchpanel-6.18/Module.symvers)
echo "=== Building fingerprint-6.18 ==="
cp -a "$MODSRC/fingerprint-6.18" "$ACEPRO_WORK/fingerprint-6.18"
FP_EXTRA_SYM=""
[ -f "$TP_DIR/Module.symvers" ] && FP_EXTRA_SYM="$TP_DIR/Module.symvers"
if "${MAKE_COMMON[@]}" M="$ACEPRO_WORK/fingerprint-6.18" KBUILD_EXTRA_SYMBOLS="$FP_EXTRA_SYM" modules; then
  collect_kos "$ACEPRO_WORK/fingerprint-6.18" "fingerprint-6.18"
  record_ok "fingerprint-6.18"
else
  record_fail "fingerprint-6.18"
fi

# 7. dataipa-6.18 (gsi -> ipa) + datarmnet-6.18
echo "=== Building dataipa-6.18 ==="
cp -a "$MODSRC/dataipa-6.18" "$ACEPRO_WORK/dataipa-6.18"
IPA_DIR="$ACEPRO_WORK/dataipa-6.18"
find "$IPA_DIR" \( -name 'Kbuild*' -o -name '*.h' \) -exec sed -i "s|/var/tmp/dataipa-6.18|$IPA_DIR|g" {} +
if "${MAKE_COMMON[@]}" M="$IPA_DIR/drivers/platform/msm/gsi" modules && \
   "${MAKE_COMMON[@]}" M="$IPA_DIR/drivers/platform/msm/ipa" KBUILD_EXTRA_SYMBOLS="$IPA_DIR/drivers/platform/msm/gsi/Module.symvers" modules; then
  collect_kos "$IPA_DIR" "dataipa-6.18"
  record_ok "dataipa-6.18"
else
  record_fail "dataipa-6.18"
fi

echo "=== Building datarmnet-6.18 ==="
cp -a "$MODSRC/datarmnet-6.18" "$ACEPRO_WORK/datarmnet-6.18"
RMNET_DIR="$ACEPRO_WORK/datarmnet-6.18"
find "$RMNET_DIR" \( -name 'Kbuild*' -o -name '*.h' \) -exec sed -i "s|/var/tmp/dataipa-6.18|$IPA_DIR|g; s|/var/tmp/datarmnet-6.18|$RMNET_DIR|g" {} +
if "${MAKE_COMMON[@]}" M="$RMNET_DIR/core" KBUILD_EXTRA_SYMBOLS="$IPA_DIR/drivers/platform/msm/ipa/Module.symvers" modules; then
  collect_kos "$RMNET_DIR/core" "datarmnet-6.18"
  record_ok "datarmnet-6.18"
else
  record_fail "datarmnet-6.18"
fi

# 8. video-driver-6.18
echo "=== Building video-driver-6.18 ==="
cp -a "$MODSRC/video-driver-6.18" "$ACEPRO_WORK/video-driver-6.18"
VID_DIR="$ACEPRO_WORK/video-driver-6.18"
if "${MAKE_COMMON[@]}" M="$VID_DIR" VIDEO_ROOT="$VID_DIR" CONFIG_ARCH_WAIPIO=y modules; then
  collect_kos "$VID_DIR" "video-driver-6.18"
  record_ok "video-driver-6.18"
else
  record_fail "video-driver-6.18"
fi

# 9. camera-kernel-6.18
echo "=== Building camera-kernel-6.18 ==="
cp -a "$MODSRC/camera-kernel-6.18" "$ACEPRO_WORK/camera-kernel-6.18"
CAM_DIR="$ACEPRO_WORK/camera-kernel-6.18"
sed -i "s|/var/tmp/camera-kernel-6.18|$CAM_DIR|g" "$CAM_DIR/config/cape.mk"
if "${MAKE_COMMON[@]}" M="$CAM_DIR" CAMERA_KERNEL_ROOT="$CAM_DIR" KERNEL_ROOT="$ACEPRO_KSRC" MODNAME=camera CONFIG_ARCH_CAPE=y modules; then
  collect_kos "$CAM_DIR" "camera-kernel-6.18"
  record_ok "camera-kernel-6.18"
else
  record_fail "camera-kernel-6.18"
fi

# 10. audio-kernel-6.18 + tfa98xx-v6_dlkm.ko
echo "=== Building audio-kernel-6.18 ==="
cp -a "$MODSRC/audio-kernel-6.18" "$ACEPRO_WORK/audio-kernel-6.18"
AUD_DIR="$ACEPRO_WORK/audio-kernel-6.18"
if "${MAKE_COMMON[@]}" M="$AUD_DIR" \
  MODNAME=qti_audio AUDIO_ROOT="$AUD_DIR" CONFIG_ARCH_WAIPIO=y \
  EXTRA_CFLAGS="-Wno-error -Wno-incompatible-pointer-types-discards-qualifiers -Wno-missing-prototypes -Wno-unused-function -Wno-unused-variable -I$AUD_DIR/include -I$AUD_DIR/include/uapi -I$AUD_DIR/include/uapi/audio -I$AUD_DIR/compat618/inc -include $AUD_DIR/config/waipioautoconf.h -include $AUD_DIR/compat618/audio_618_compat.h" \
  modules; then
  collect_kos "$AUD_DIR" "audio-kernel-6.18"
  record_ok "audio-kernel-6.18"
else
  record_fail "audio-kernel-6.18"
fi

# 10b. tfa98xx-v6_dlkm.ko (from /opt/op_src)
TFA_SRC=$(find "$ACEPRO_OP_SRC" -type d -name "tfa98xx-v6" 2>/dev/null | head -n 1 || true)
if [ -n "$TFA_SRC" ] && [ -f "$AUD_DIR/Module.symvers" ]; then
  echo "=== Building tfa98xx-v6_dlkm.ko from $TFA_SRC ==="
  mkdir -p "$ACEPRO_WORK/tfa98xx-v6"
  cp -a "$TFA_SRC/." "$ACEPRO_WORK/tfa98xx-v6/"
  python3 - "$ACEPRO_WORK/tfa98xx-v6/tfa98xx_v6.c" "$ACEPRO_WORK/tfa98xx-v6/tfa_container_v6.c" "$ACEPRO_WORK/tfa98xx-v6/tfa_dsp_v6.c" <<'PY'
import sys, re
from pathlib import Path
for fp in sys.argv[1:]:
    p = Path(fp)
    if not p.exists(): continue
    s = p.read_text()
    s = s.replace('strlcpy(', 'strscpy(')
    s = s.replace('PDE_DATA(', 'pde_data(')
    s = s.replace('FW_ACTION_HOTPLUG', 'FW_ACTION_UEVENT')
    s = s.replace('SND_SOC_DAIFMT_CBS_CFS', 'SND_SOC_DAIFMT_CBC_CFC')
    s = s.replace('SND_SOC_DAIFMT_MASTER_MASK', 'SND_SOC_DAIFMT_CLOCK_PROVIDER_MASK')
    s = s.replace('struct bin_attribute *', 'const struct bin_attribute *')
    s = s.replace('GPIOF_DIR_IN', '1')
    s = re.sub(r'devm_gpio_free\([^;]+\);', '/* devm auto-frees */', s)
    s = s.replace('SLAB_MEM_SPREAD', '0')
    m = re.search(r'static int tfa98xx_i2c_remove\(struct i2c_client \*(\w+)\)', s)
    if m:
        idx = m.start()
        end = s.index('\n}\n', idx)
        body = s[idx:end+3].replace('static int tfa98xx_i2c_remove(', 'static void tfa98xx_i2c_remove(', 1)
        body = re.sub(r'\breturn\s+[^;]+;', 'return;', body)
        s = s[:idx] + body + s[end+3:]
    s = re.sub(r'static int tfa98xx_i2c_probe\(struct i2c_client \*(\w+),\s*const struct i2c_device_id \*(\w+)\)',
               r'static int tfa98xx_i2c_probe(struct i2c_client *\1)', s)
    p.write_text(s)
PY
  cat > "$ACEPRO_WORK/tfa98xx-v6/Kbuild" <<EOF
obj-m := tfa98xx-v6_dlkm.o
tfa98xx-v6_dlkm-y := tfa98xx_v6.o tfa_container_v6.o tfa_dsp_v6.o tfa_init_v6.o
ccflags-y += -I$ACEPRO_WORK/tfa98xx-v6 -I$AUD_DIR/include -I$AUD_DIR/include/uapi -I$AUD_DIR/compat618/inc -DCONFIG_SND_SOC_TFA98XX=1 -DOPLUS_ARCH_EXTENDS=1 -DOPLUS_FEATURE_SPEAKER_MUTE=1 -Wno-error -Wno-missing-prototypes -Wno-unused-function -Wno-unused-variable -Wno-implicit-fallthrough
EOF
  if "${MAKE_COMMON[@]}" M="$ACEPRO_WORK/tfa98xx-v6" KBUILD_EXTRA_SYMBOLS="$AUD_DIR/Module.symvers" modules; then
    collect_kos "$ACEPRO_WORK/tfa98xx-v6" "audio-kernel-6.18"
    record_ok "tfa98xx-v6"
  else
    record_fail "tfa98xx-v6"
  fi
fi

# 11. msm_kgsl.ko (from /var/tmp/kgsl-6.18)
if [ -d "$ACEPRO_KGSL_SRC" ]; then
  echo "=== Building kgsl-6.18 ==="
  mkdir -p "$ACEPRO_WORK/kgsl-6.18"
  rsync -a --exclude='*.o' --exclude='*.ko' --exclude='*.cmd' --exclude='*.mod*' --exclude='Module.symvers' --exclude='modules.order' "$ACEPRO_KGSL_SRC/" "$ACEPRO_WORK/kgsl-6.18/"
  KGSL_DIR="$ACEPRO_WORK/kgsl-6.18"
  python3 - "$KGSL_DIR/compat_inc/soc/qcom/socinfo.h" <<'PY2'
from pathlib import Path
import sys, re
p = Path(sys.argv[1])
t = p.read_text()
for fn in ['socinfo_get_feature_code', 'socinfo_get_pcode', 'socinfo_get_partinfo_part_name', 'socinfo_get_partinfo_chip_id', 'socinfo_get_partinfo_vulkan_id']:
    t = re.sub(rf'(?:static inline\s+)?([^\n;]*\b{fn}\s*\([^)]*\))\s*\{{[^}}]*\}}', r'extern \1;', t)
p.write_text(t)
PY2
  if "${MAKE_COMMON[@]}" M="$KGSL_DIR" KGSL_PATH="$KGSL_DIR" KERNEL_SRC="$ACEPRO_KSRC" CONFIG_ARCH_WAIPIO=y \
    EXTRA_CFLAGS="-I$KGSL_DIR/compat_inc -I$KGSL_DIR/compat_inc/uapi -include $KGSL_DIR/kgsl_618_compat.h -Wno-error -Wno-missing-prototypes -Wno-unused-function -Wno-unused-variable -Wno-implicit-fallthrough" \
    modules; then
    collect_kos "$ACEPRO_WORK/kgsl-6.18" "kgsl-6.18"
    record_ok "kgsl-6.18"
  else
    record_fail "kgsl-6.18"
  fi
fi


# 12. oplus-fengchi2-6.18 (Full 19-module OPLUS Fengchi 2.0 + Ecosystem Suite, dependency-ordered)
if [ -d "$MODSRC/oplus-fengchi2-6.18" ]; then
  bdir="$ACEPRO_WORK/oplus-fengchi2-6.18"
  odir="$ACEPRO_OUT/oplus-fengchi2-6.18"
  rm -rf "$bdir" "$odir" && mkdir -p "$bdir" "$odir"
  cp -a "$MODSRC/oplus-fengchi2-6.18/." "$bdir/"
  s_sa="$bdir/cpu/sched_assist/Module.symvers"
  s_lock="$bdir/synchronize/Module.symvers"
  s_scx="$bdir/cpu/sched_ext/Module.symvers"
  s_osv="$bdir/mm/mm_osvelte/Module.symvers"
  fc_items=(
    "cpu/sched_assist|"
    "synchronize|$s_sa"
    "cpu/sched_ext|$s_sa $s_lock"
    "cpu/game_opt|$s_sa $s_lock $s_scx"
    "cpu/cape_sched_opt|"
    "ipc|$s_sa $s_lock"
    "hans|"
    "network/oplus_game_first|"
    "network/linkpower_module|"
    "mm/mm_osvelte|$s_sa"
    "mm/dynamic_readahead|$s_sa"
    "mm/kshrink_slabd|"
    "mm/kswapd_opt|"
    "mm/mglru_opt|$s_sa"
    "mm/mm_misc|"
    "mm/pcppages_opt|"
    "mm/proactive_compact|"
    "mm/uxmem_opt|$s_sa $s_osv $s_scx"
    "mm/zram_opt|$s_sa $s_osv $s_scx"
  )
  fc_ok=1
  for entry in "${fc_items[@]}"; do
    rel="${entry%%|*}"
    syms="${entry#*|}"
    echo "=== Building oplus-fengchi2-6.18/$rel ==="
    if "${MAKE_COMMON[@]}" M="$bdir/$rel" KBUILD_EXTRA_SYMBOLS="$syms" modules; then
      cp "$bdir/$rel"/*.ko "$odir/"
    else
      fc_ok=0
      record_fail "oplus-fengchi2-6.18/$rel"
    fi
  done
  if [ "$fc_ok" -eq 1 ]; then
    record_ok "oplus-fengchi2-6.18"
  fi
fi

echo ""
echo "================ SUMMARY ================"
echo "PASS (${#PASS_LIST[@]}): ${PASS_LIST[*]}"
echo "FAIL (${#FAIL_LIST[@]}): ${FAIL_LIST[*]}"
echo "Total OOT .ko built: $(find "$ACEPRO_OUT" -name '*.ko' | wc -l)"

# 100% modversions CRC verification across ALL built OOT .ko
python3 - "$ACEPRO_KOUT/Module.symvers" "$ACEPRO_WORK" "$ACEPRO_OUT" <<'PY'
import sys, subprocess
from pathlib import Path

syms = {}
for sv in [Path(sys.argv[1])] + list(Path(sys.argv[2]).rglob('Module.symvers')):
    if not sv.exists(): continue
    for line in sv.read_text().splitlines():
        parts = line.split()
        if len(parts) >= 2:
            syms[parts[1]] = int(parts[0], 16)

kos = sorted(Path(sys.argv[3]).rglob('*.ko'))
bad = []
checked = 0
for ko in kos:
    out = subprocess.check_output(['modprobe', '--dump-modversions', str(ko)], text=True, stderr=subprocess.STDOUT)
    for line in out.splitlines():
        parts = line.split()
        if len(parts) >= 2:
            crc = int(parts[0], 16)
            name = parts[1]
            checked += 1
            if name not in syms:
                bad.append((ko.name, name, f"MISSING (ko={hex(crc)})"))
            elif syms[name] != crc:
                bad.append((ko.name, name, f"MISMATCH ko={hex(crc)} vs symvers={hex(syms[name])}"))
print(f"CRC check: {len(kos)} .ko files, {checked} symbol refs verified, {len(bad)} errors")
for item in bad[:30]:
    print("  CRC ERR:", item)
sys.exit(1 if bad else 0)
PY
