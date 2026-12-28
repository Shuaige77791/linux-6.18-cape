# 一加 Ace Pro (`cape` / SM8475) — 风驰游戏内核 2.0 (`HMBird II / sched_ext`) 全家桶移植文档

> 日期：2026-12-28
> 内核基线：Linux **6.18.39 ACK** (`6.18.39-4k-g4b474b100428`) + Android 17 / ColorOS 17
> 状态：**内核 + `.BTF` + 全套 77 颗外置模块（58 硬件 + 19 风驰 2.0 生态，含真机防死锁修复）全量编译通过、全部 CRC 0 错误、3 个 `.bpf.o` kfunc 0 缺失**

---

## 1. 移植内容总览（第一 + 第二梯队全量完成）

### 1.1 新增全套风驰 2.0 生态模块：`android17-bringup/modules/oplus-fengchi2-6.18/`（19 颗 `.ko`）
移植自 OnePlus 16 (`SM8975`) 原生 6.18 HMBird II 与 `one899` 9RT 6.18 已发布风驰 2.0 源码（全部去硬编码路径、SM8475 安全、带 split `.BTF`）：

**第一梯队 — 核心风驰 2.0 调度与 GameOpt 栈（5 颗）**：
1. `oplus_bsp_sched_assist.ko`：OPLUS UX 线程识别（`test_task_ux` / `oplus_get_ux_state`），彻底替代空壳回退
2. `oplus_locking_strategy.ko`：OPLUS 锁保护与锁抢占优化（`mutex` / `rwsem` / `futex` / `percpu_rwsem`）
3. `oplus_bsp_sched_ext.ko`：HMBird II 核心驱动（含 **`one899` 真机 6.18 两项防死机修复**：`hmbird_gov_cpuperf_update()` 绕过跨核 `rq->lock` 死锁与 `scx_error` + per-CPU `hb_bpf_lock_stack` 200ms 死锁逃生栈 + `hb_bpf_task_sched_prop_with_scene`；保留完整 `.BTF` / `.BTF.base` / `.BTF_ids`）
4. `oplus_bsp_game_opt.ko`：完整 `/proc/game_opt/*` 引擎（渲染线程、帧负载、重负载提频、GPU 控制、CPU 限频），与 V2 `vendor.oplus.hardware.gameopt-service` 闭环
5. `cape_sched_opt.ko`：OP15 Binder UX 继承 + RT `uclamp_min` 1024→256 封顶 + mutex handoff 防死锁

**第二梯队 — OPLUS IPC / 墓碑 / 网络 / 内存优化生态（14 颗）**：
6. `oplus_binder_strategy.ko`（Binder 异步 UX 调度）
7. `oplus_sys_hans.ko`（HANS 墓碑冻结）
8. `oplus_game_first.ko`（游戏网络优先）
9. `oplus_network_linkpower_module.ko`（QCOM LinkPower / 心跳代理）
10. `oplus_bsp_mm_osvelte.ko`（OPLUS 内存框架）
11. `oplus_bsp_dynamic_readahead.ko`（动态预读）
12. `oplus_bsp_kshrink_slabd.ko`（Slab 异步回收）
13. `oplus_bsp_kswapd_opt.ko`（kswapd 优化）
14. `oplus_bsp_mglru_opt.ko`（MGLRU 调优）
15. `oplus_bsp_mm_misc.ko`（内存慢路径统计）
16. `oplus_bsp_pcppages_opt.ko`（PCP 页优化）
17. `oplus_bsp_proactive_compact.ko`（主动内存规整控制）
18. `oplus_bsp_uxmem_opt.ko`（UX 内存页池优化）
19. `oplus_bsp_zram_opt.ko`（ZRAM 优化）

### 1.2 推荐模块加载顺序（按依赖链）
```
1. oplus_bsp_sched_assist.ko
2. oplus_locking_strategy.ko
3. oplus_bsp_sched_ext.ko
4. oplus_bsp_game_opt.ko
5. cape_sched_opt.ko
6. oplus_binder_strategy.ko
7. oplus_sys_hans.ko
8. oplus_game_first.ko
9. oplus_network_linkpower_module.ko
10. oplus_bsp_mm_osvelte.ko
11. oplus_bsp_dynamic_readahead.ko / kshrink_slabd / kswapd_opt / mglru_opt / mm_misc / pcppages_opt / proactive_compact
12. oplus_bsp_uxmem_opt.ko / oplus_bsp_zram_opt.ko
```

### 1.3 内核补丁（5 个，位于 `patches/`）
1. `0006-hmbird-ii-bpf-verifier-rq-rcu-and-iter-widening.patch`
2. `0007-hmbird-ii-sched-fair-ignore-scx-in-vendor-newidle-retry.patch`
3. `0008-soc-qcom-socinfo-expose-chip-family-sysfs.patch`
4. `0009-smcinvoke-fix-u32-txn-id-format.patch`
5. `0010-hmbird-ii-scx-612-kfunc-compat-aliases.patch`（内核原生暴露 `scx_bpf_dispatch` / `scx_bpf_consume`，通吃 6.12 与 6.18 两代 `vendor.oplus.hmbird.apex`）

---

## 2. 离线校验实测结果
- **内核产物**：`Image` + `sm8450-cape.dtb` + **215** 树内 `.ko`
- **外置模块产物**：**77 颗 `.ko`**（58 硬件 + 19 风驰生态），`vermagic` 100% 统一为 `6.18.39-4k-g4b474b100428`，所有符号 CRC **0 错误**
- **BPF 校验**：针对 `vendor.oplus.hmbird.apex` 内全部 3 个 `.bpf.o`（`hmbird_II` / `multimedia` / `CameraScene`）逐条校验：**0 缺失 kfunc，0 重复 BTF ID**

## 3. 配套用户态成品镜像（位于 `C:\op618_work\`）
- `vendor_a_618_hmbird.img`（已注入 `vendor.oplus.hmbird.apex` + `32.0 + SM8475` 112 行 SELinux）
- `odm_a_618_hmbird.img`（已切换为 V2 `/system_ext/bin/vendor.oplus.hardware.gameopt-service`）
- `system_ext.img`（ColorArchive 17.0.2 9RT 版，含 `oplusHmbirdBpfManager` + `martini_cosa_fengchi2` + `r508d`/`r508e` SELinux）

## 4. 致谢 / Credits
- **one899** — [one899/android_kernel_modules_and_devicetree_oneplus_martini](https://github.com/one899/android_kernel_modules_and_devicetree_oneplus_martini)（6.18 完整风驰 2.0 生态模块源码与真机死锁/调频修复）
- **JlANBA (Shaosu)** — [JlANBA/op13_hmbird_II_6.18](https://github.com/JlANBA/op13_hmbird_II_6.18)（6.18 BPF verifier & CFS/SCX 补丁）
- **QQiuAaaa** — Ace Pro (`cape`) 6.18 硬件模块 bring-up
- **OnePlusOSS** — SM8975 Linux 6.18 开源内核与 HMBird II 基础实现
