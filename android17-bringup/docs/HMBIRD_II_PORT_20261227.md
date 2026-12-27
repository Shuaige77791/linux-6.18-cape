# 一加 Ace Pro (`cape` / SM8475) — 风驰游戏内核 2.0 (`HMBird II / sched_ext`) 移植文档

> 日期：2026-12-27
> 内核基线：Linux **6.18.39 ACK** (`6.18.39-4k-g9cbf102967e8`) + Android 17 / ColorOS 17 (`PYB110_17.0.2.301`)
> 状态：**内核 + `.BTF` + `oplus_bsp_sched_ext.ko` + 全套 19 套外置模块（59 `.ko`）全量编译与 4,600 条符号 CRC / BTF 校验通过，待实机上机验证**

---

## 1. 移植内容总览（第一阶段）

### 1.1 新增外置模块：`android17-bringup/modules/hmbird-ii-6.18/`
移植自 OnePlus 16 (`SM8975`) 原生 Linux 6.18 HMBird II 驱动（参考 `JlANBA/op13_hmbird_II_6.18` @ `97fb73ff63b7`），编译输出 `oplus_bsp_sched_ext.ko`（strip 后 391 KB，保留完整 `.BTF` / `.BTF.base` / `.BTF_ids`）：
- **50+ 个原生 6.18 BPF kfuncs**（`hb_bpf_is_ux`、`hb_bpf_cpuperf_set`、`hb_bpf_find_user_dsq`、`hb_bpf_dsq_first_task`、`hb_bpf_dsq_next_task`、`hb_bpf_lpm_disallow_touch`、`hb_bpf_get_allow_mask`、`hb_bpf_hmbird_II_init_deinit`、`hb_bpf_kick_cpu_if_idle`、`hb_bpf_resched_curr`、`hb_bpf_boost_soft_min_freq` 等）
- **`hmbird` cpufreq governor**（`MAX_CLUSTERS = 4`，通过 `topology_cluster_id(cpu)` 动态适配 SM8475 4+3+1 三簇拓扑）
- **28 个 `/proc/sys/hmbird_II/` 运行时调参接口** + shadow tick + CameraScene + DFX/minidump
- **SM8475 / GKI 独立适配**：
  - `compat/linux/sa_common.h`：提供 OPLUS `SA_TYPE_*` / `SCHED_ASSIST_UX_MASK` 常量及在未加载 `oplus_bsp_sched_assist` 时的 `oplus_get_ux_state()` / `get_oplus_task_struct()` / `test_task_is_fair()` 干净回退
  - `main.c`：保留 32,768 槽无锁 `scx_entity_pool`（不破坏 GKI `task_struct` ABI），补充 `g_opt_enable = 1` 与 `test_task_ux()` 独立回退
  - `Kbuild`：使用 `$(src)` / `$(srctree)` 相对路径，无硬编码绝对路径，无 WALT 硬依赖

### 1.2 新增内核补丁：`android17-bringup/kernel-patches/`
在既有基线（`ColorArchive/android_kernel_common_6.18_cape` @ `4c58080757a9` + `0004-ath11k` + `0004-qseecom` + `0005-msm-dpu`）基础上新增 4 个补丁：
1. `0006-hmbird-ii-bpf-verifier-rq-rcu-and-iter-widening.patch`：允许 6.18 BPF verifier 遍历 `struct rq` 匿名联合 RCU 指针（`donor`/`curr`/`idle`）并在迭代器深度 ≥ 8 时拓宽标量边界，确保 HMBird II BPF 程序通过校验。
2. `0007-hmbird-ii-sched-fair-ignore-scx-in-vendor-newidle-retry.patch`：在 `pick_next_task_fair()` 过滤非 `fair_sched_class` 任务，避免 SCX 切换卸载时误把 SCX 任务当 CFS 处理。
3. `0008-soc-qcom-socinfo-expose-chip-family-sysfs.patch`：通过 `soc_device_attribute.custom_attr_group` 暴露 `/sys/devices/soc0/chip_family`（`0x%x`），修复 `init.kernel.post_boot.sh` 无法命中 `"0x82"` 导致 `init.kernel.post_boot-cape.sh`（`compaction_proactiveness=0` 等 VM 调优）整套被跳过的问题。
4. `0009-smcinvoke-fix-u32-txn-id-format.patch`：修复 `smcinvoke.c:2687` 的 `%llu` → `%u`（匹配 5.10 ABI `__u32 txn_id`，消除 Clang 20 `-Werror,-Wformat`）。

### 1.3 必须开启的内核配置
- `CONFIG_SCHED_CLASS_EXT=y`
- `CONFIG_DEBUG_INFO_BTF=y`、`CONFIG_DEBUG_INFO_BTF_MODULES=y`、`CONFIG_MODULE_ALLOW_BTF_MISMATCH=y`（需 `pahole >= 1.27`，实测使用 AOSP `main-kernel-2026` 预编译 `linux_musl-x86/bin/pahole` v1.27，以支持 ZSTD 压缩 DWARF 与 >4096 per-CPU 变量）
- 同时在 `scripts/build_kernel_618_repro.sh` 补全了此前漏开的 `DRM_PANEL_ONEPLUS_RM692E5=m`、`QTEE_SHM_BRIDGE=y`、`QCOM_SMCINVOKE_COMPAT=m`、`QSEECOM_COMPAT=m`、`QCOM_SOCINFO=y`、`POWER_SEQUENCING_QCOM_WCN=m`。

---

## 2. 构建与校验结果（实测）

- **工具链**：AOSP `clang-r547379` (Clang 20.0.0) + AOSP `main-kernel-2026` `pahole v1.27`
- **内核产物**：`Image` (42 MB)、`qcom/sm8450-cape.dtb` (188 KB)、`vmlinux` (`.BTF` = 0x6b761b ≈ 7.0 MB, `.BTF_ids` = 0x1208)、215 个树内 `.ko`（全带 split `.BTF`）
- **外置模块产物**：**20/20 任务通过，59 个 `.ko`（含 `oplus_bsp_sched_ext.ko`、`msm_kgsl.ko`、AudioReach 30 模块、CamX、IPA/RMNET、触摸、指纹、传感器等）**
- **一致性校验**：
  - 59/59 外置 `.ko` 的 `vermagic` 100% 统一为 `6.18.39-4k-g9cbf102967e8 SMP preempt mod_unload modversions aarch64`
  - `modprobe --dump-modversions` 对照 `Module.symvers`：**4,600 条符号引用 0 错误**
  - `llvm-strip --strip-debug` 后 `oplus_bsp_sched_ext.ko` 完整保留 `.BTF` (37 KB)、`.BTF.base`、`.BTF_ids` (0x1b0)

---

## 3. 实机验证清单（待有设备后执行）

1. 随新 `boot_a` (`Image` + 215 树内 `.ko`) 与 `vendor_dlkm_a` (59 外置 `.ko`) 一起刷入（严格仅动 Slot A，禁 fastbootd，先在 Recovery `insmod /tmp/oplus_bsp_sched_ext.ko` 热测）。
2. 开机后检查：
   ```sh
   adb shell "ls -l /sys/devices/soc0/chip_family && cat /sys/devices/soc0/chip_family"
   adb shell "cat /proc/sys/vm/compaction_proactiveness"   # 期望变为 0
   adb shell "ls -la /proc/sys/hmbird_II/ | head -n 35"
   adb shell "cat /sys/kernel/sched_ext/state 2>/dev/null; dmesg | grep -iE 'hmbird|scx|sched_ext|btf' | tail -n 60"
   ```
3. 若 ColorOS 17 (`PYB110`) 用户态 `IOplusHmbirdService` / `libhmbirdm.so` 触发 SELinux 拦截，按 `logcat -b all | grep avc` 补充 `sepolicy.rule` 放行 `bpf` / `sched_ext` 权限即可。

---

## 4. 致谢 / Credits

- **JlANBA (Shaosu)** — [JlANBA/op13_hmbird_II_6.18](https://github.com/JlANBA/op13_hmbird_II_6.18)（OnePlus 16 原生 6.18 HMBird II 驱动源码、BPF verifier 与 CFS/SCX 补丁）
- **palazik** / **walunt236** — OnePlus 13 Linux 6.18 GKI 社区基线与性能适配
- **OnePlusOSS** — SM8975 Linux 6.18 开源内核与 `oplus_bsp_sched_ext` 基础实现
- **QQiuAaaa** — 一加 Ace Pro (`cape`) Android 17 / Linux 6.18 全套硬件模块 bring-up
