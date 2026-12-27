# 一加 Ace Pro (PLK110 / cape) 指纹修复包 — 2026-12-23

本目录是为修复 **Linux 6.18.39 ACK + ColorOS 17 屏下指纹无法录入** 准备的第一版修复补丁与预编译模块。
所有改动均基于 PR #1（`Shuaige77791/linux-6.18-cape` @ `7b4cd5a9df4e` / `android17-bringup/`）审计得出，并已在本地 6.18.39 内核树上完成编译与 modversion CRC 校验。

> 当前环境无设备连接，**尚未实机验证**，也**未刷入/未提交 GitHub**。

---

## 一、审计后确认的问题（按根因）

1. **HAL 写 `/sys/kernel/oplus_display/hbm` 无节点，且面板驱动没有 FOD HBM + UI_READY 链路**
   - 从 `odm/bin/hw/vendor.oplus.hardware.biometrics.fingerprint@2.1-service_uff` 确认 HAL 使用：
     - `/dev/fingerprint_dev`（driver 事件通道）
     - `/proc/devinfo/lcd`（需要包含 `BOE`，现有 `oplus_devinfo_lcd.ko` 已提供）
     - `/sys/class/backlight/panel0-backlight/brightness`（PR 面板驱动已提供）
     - `/sys/kernel/oplus_display/hbm`（**缺失** -> HAL 日志 `no hbm path available`，无法点亮 HBM）
     - `/proc/touchpanel/fp_enable`（S3910 触摸驱动提供）
   - 原厂 5.10 在 `oplus_onscreenfingerprint.c` 中通过 `msm_drm_notifier_call_chain(MSM_DRM_ONSCREENFINGERPRINT_EVENT, ...)` 发送 `UI_READY / UI_DISAPPEAR`；`fp_driver.c` 的 `oplus_fb_notifier_call()` 只认 `val == 0x10` 才向 HAL 上报 `E_FP_LCD` UI_READY。
   - PR 的 `panel-oneplus-rm692e5.c` 只发送 BLANK 事件，没有 HBM 命令、没有 `0x10` 通知，导致 HAL `waitUiready failed, notifytouchup`，录入流程直接放弃。

2. **指纹驱动的触摸事件通知被编译成空桩，且结构体 ABI 不匹配**
   - `build_peripherals_618.sh` 生成的 `compat/fp_618_compat.h` 中：
     - `touchpanel_event_register_notifier/unregister/call_notifier` 被写成 `static inline { return 0; }` 空函数；
     - `struct touchpanel_event` 多出 `struct __kernel_old_timeval time` 字段且字段顺序与真实 `modules/touchpanel-6.18/touchpanel_notify/touchpanel_event_notify.h` 不同。
   - 结果：`uff_fp_driver.ko` 注册不上 notifier，收不到 S3910 的触摸按下/抬起（`E_FP_TP`），且即使链接真实实现也会读错 `x/y/touch_state/area_rate`。

3. **`oplus_fp_common.ko` 无匹配 DT 节点，`/proc/lcd_type` 恒为 `unknown`**
   - 实机 DTB 只有 `fingerprint_dev` (`compatible = "oplus,fp_spi"`)，没有 `oplus,uff_fp` 节点，`oplus_fp_common` 不会 probe；不过审计 HAL 二进制确认 HAL 并不读取 `/proc/fp_id` / `/proc/lcd_type`，所以这不是主阻断，仅做 `/proc/lcd_type` 修正（默认 `boe`）。
   - 注意：后续如需 `/proc/fp_id`，需要从原厂 DTB/硬件确认 `oplus,fp_gpio_*` 引脚后再补节点，不要猜测。

4. **DTB 构建脚本 LDO 电源写错**
   - `build_peripherals_dtb_618.sh` 里 `fingerprint_dev` 的 `ldo-supply = <&vreg_l9c_2p96>`（UFS 的 LDO9）与原厂/实机 DTB 不符；`cape_final_live.dts` 和原厂 `oplus_uff_sm8475.dtsi` 实际为 PM8350C **L11C / ldo11**（3.0–3.5V，`regulator-allow-set-load`）。
   - 另注意本地 `sm8450-cape.dts` / ColorArchive 仓源文件当前并未定义 `ldo11` 节点，而 `cape_final_live.dts` 中已有 `ldo11`；若重新编译内核 DTB，需要把 `ldo11` 补入 `sm8450-cape.dts`（参考 `cape_final_live.dts` 6177 行）。

---

## 二、本次修复内容

### 1. 面板驱动：`0001-panel-rm692e5-hbm-fod.patch`
修改 `drivers/gpu/drm/panel/panel-oneplus-rm692e5.c`：
- 新增 `/sys/kernel/oplus_display/hbm`（0644，`hbm` show/store）与 `panel_serial_number`（0444）节点；
- 新增 `oneplus_rm692e5_set_hbm()`：
  - ON：`FE 00` -> 等待 9ms -> `51 0F FF`（等同原厂 RM692E5 HBM ON DCS 序列）；
  - OFF：`FE 00` -> 恢复缓存/当前普通背光 DBV；
  - 在 HBM ON 后等待 20ms 发送 `MSM_DRM_ONSCREENFINGERPRINT_EVENT (0x10)`，`data = &ui_ready (1)`；OFF 发送 `0`（UI_DISAPPEAR）。
- `oneplus_rm692e5_bl_update_status()`：HBM 激活期间缓存 DBV 并过滤背光写入（与原厂 `oplus_ofp_backlight_filter()` 行为一致），HBM OFF 时恢复。
- `oneplus_rm692e5_disable()`：若 HBM 处于开启状态，关闭并发送 UI_DISAPPEAR。
- 增加 `bl_lock` 互斥锁、`hbm_on` 与 `last_dbv` 状态。

> 原厂 DCS 参考：`/opt/op_src/vendor/qcom/proprietary/display-devicetree/display/dsi_panel_oplus_boe_rm692e5_1080_2412_dsc_cmd.dtsi`

### 2. 指纹模块：`0002-fingerprint-6.18-notifier-lcd-type.patch`
修改 `android17-bringup/modules/fingerprint-6.18/`：
- `compat/fp_618_compat.h`：删除 `touchpanel_event_*` 空桩及错误结构体定义，改为包含真实 `touchpanel_event_notify.h`，仅保留 `devm_gpio_request` 兼容包装；
- `compat/touchpanel_event_notify.h`：PR 仓库内该文件本身已是正确布局，问题在于 `build_peripherals_618.sh` 会用错误模板覆盖它；修复后的脚本直接复制真实头文件；
- `Kbuild`：相对路径替代硬编码 `/var/tmp/cape-peripherals-6.18/...`，并增加 `-DCONFIG_TOUCHPANEL_NOTIFY=1`；
- `fp_driver.c`：`fp_remove` 改用 `msm_drm_unregister_client()`（原代码注册用的是 `msm_drm_register_client`，注销却用 `fb_unregister_client`）；
- `oplus_fp_common.c`：6.18 GKI 不导出 `saved_command_line`，`/proc/lcd_type` 默认返回 `boe`（PLK110 为 BOE RM692E5）。

**构建注意**：`uff_fp_driver.ko` 现在依赖 `oplus_bsp_tp_notify.ko` 导出符号（`touchpanel_event_*`），modpost 会自动写入 `depends: oplus_bsp_tp_notify`。加载顺序必须 `oplus_bsp_tp_notify.ko` 在 `uff_fp_driver.ko` 之前；构建时需把 notifier 模块的 `Module.symvers` 传给 `KBUILD_EXTRA_SYMBOLS`（CRC 已核对一致：`call=0x767ce733`、`register=0xc301decf`、`unregister=0x4373230b`）。

### 3. 构建脚本 + DTS：`0003-build-scripts-fp-dtb.patch`、`0004-dts-cape-ldo11.patch`
- `build_peripherals_618.sh`：使用真实 touchpanel notifier 头；先构建 `oplus_bsp_tp_notify.ko` 并通过 `KBUILD_EXTRA_SYMBOLS` 提供 CRC；同步上述 `fp_driver.c` / `oplus_fp_common.c` 修改（注：脚本里仍保留作者本机的 `/home/qqqiuci/...` 路径，仅同步了指纹相关修复）；
- `build_peripherals_dtb_618.sh`：`ldo-supply` 由 `&vreg_l9c_2p96` 改为 `&vreg_l11c_3p0`（与实机 `cape_final_live.dts` / 原厂一致）；
- `arch/arm64/boot/dts/qcom/sm8450-cape.dts`（0004）：补入 PM8350C `vreg_l11c_3p0: ldo11` 节点（3.0–3.5V、`regulator-allow-set-load`、allowed modes LPM/HPM），使 `&vreg_l11c_3p0` 标签存在并匹配 `cape_final_live.dts`（已编译 `qcom/sm8450-cape.dtb` 验证通过）。

---

## 三、预编译模块与 vermagic

目录 `modules/` 下提供两套 vermagic 以便匹配当前手机运行的内核（先执行 `adb shell uname -r` 确认）：

| 目录 | vermagic | 适用 |
| :--- | :--- | :--- |
| `modules/g2cacdafc53bc/` | `6.18.39-4k-g2cacdafc53bc-dirty` | PR #1 交付脚本 `rebuild_dlkm_618b.sh` 中硬编码的 `KREL`（ColorArchive 仓 `2cacdafc53bc`） |
| `modules/g04b584496c29/` | `6.18.39-4k-g04b584496c29-dirty` | 本地当前 `out-gki` 内核构建版本（`04b584496c29` 基线） |

每个目录包含：
- `panel-oneplus-rm692e5.ko`（含 `/sys/kernel/oplus_display/hbm` + HBM + `0x10` UI_READY）
- `oplus_bsp_tp_notify.ko`（与 `uff_fp_driver.ko` 配套的触摸 notifier 模块，保证 CRC 一致）
- `oplus_fp_common.ko`（`/proc/lcd_type` 修正）
- `uff_fp_driver.ko`（真实 notifier 依赖 + `msm_drm_unregister_client` 修正）

所有模块已 `llvm-strip --strip-debug`，SHA256 见 `SHA256SUMS`。

---

## 四、验证步骤（Recovery 热测优先，未经许可不刷机）

1. **先确认手机运行内核版本**：
   ```sh
   adb shell uname -r
   ```
   选择匹配的 `modules/<tag>/` 目录（若都不匹配需用 `build_fpfix.sh` 重编）。

2. **Recovery 热测**（手机需先由机主手动进 Recovery，遵守"未经许可不能重启"约束）：
   ```sh
   adb push modules/<tag>/oplus_bsp_tp_notify.ko /tmp/
   adb push modules/<tag>/panel-oneplus-rm692e5.ko /tmp/
   adb push modules/<tag>/oplus_fp_common.ko /tmp/
   adb push modules/<tag>/uff_fp_driver.ko /tmp/
   adb shell "
     rmmod panel-oneplus-rm692e5 uff_fp_driver oplus_fp_common oplus_bsp_tp_notify 2>/dev/null
     insmod /tmp/oplus_bsp_tp_notify.ko
     insmod /tmp/oplus_fp_common.ko
     insmod /tmp/uff_fp_driver.ko
     insmod /tmp/panel-oneplus-rm692e5.ko
     dmesg | tail -n 80
   "
   ```
   注：若 Recovery 下未加载触摸驱动，`oplus_bsp_tp_notify.ko` 仍可加载；`uff_fp_driver` 依赖它即可。`panel` 模块可能因 Recovery 无显示链路无法完整 probe，最终需在 Android 验证 HBM/UI_READY。

3. **Android 端验证**（替换 `vendor_dlkm_a` 中对应 4 个 `.ko`，保留原有 `oplus_bsp_tp_comon`/S3910 触摸模块不变；模块加载顺序确保 `oplus_bsp_tp_notify` 在 `uff_fp_driver` 之前）：
   ```sh
   adb shell "ls -l /sys/kernel/oplus_display/hbm /sys/kernel/oplus_display/panel_serial_number /dev/fingerprint_dev /proc/touchpanel/fp_enable"
   adb shell "dmesg | grep -iE 'oplus_fp|uff_fp|fingerprint|oplus_display|hbm|fp_dev|touchpanel_event'"
   adb shell "logcat -d | grep -iE 'fingerprint|oplus_fp|uff|ui_ready|hbm|no hbm|waitUiready' | tail -n 120"
   ```
   期望：
   - `/sys/kernel/oplus_display/hbm` 存在且可读写；
   - HAL 日志不再出现 `no hbm path available`，写入 hbm=1 后 dmesg 出现 `oplus_fb_notifier_call ... val = 16` 及 `E_FP_LCD`/`UI_READY`；
   - HAL 日志出现 `enter FP_EVENT_UI_READY`，不再 `waitUiready failed`；
   - 按下指纹时 `oplus_tp_notifier_call` 收到 `touch_state=1` 并上报 `E_FP_TP`；
   - 指纹录入与解锁恢复正常。

4. **还需检查的既有环境项**：
   - 运行中的 `oplus_bsp_tp_comon.ko` 是否以 `CONFIG_TOUCHPANEL_NOTIFY` 启用编译（`nm -u` 应引用 `touchpanel_event_call_notifier`，而不是 `opticalfp_irq_handler`）；若仍是旧引用需重编触摸模块。
   - 若当前设备 DTB 中的 `fingerprint_dev` 仍指向 `&vreg_l9c_2p96`，需要改为 `ldo11`（若沿用 PR 的实机 DTB `cape_final_live.dts` 则已经是正确的 ldo11）。

---

## 五、文件清单

```text
fingerprint_fix_20261223/
├── README.md
├── SHA256SUMS
├── build_all_variants.sh          # 本地双 vermagic 构建脚本
├── modules/
│   ├── g2cacdafc53bc/             # 4 个预编译 .ko
│   └── g04b584496c29/             # 4 个预编译 .ko
├── patches/
│   ├── 0001-panel-rm692e5-hbm-fod.patch
│   ├── 0002-fingerprint-6.18-notifier-lcd-type.patch
│   ├── 0003-build-scripts-fp-dtb.patch
│   └── 0004-dts-cape-ldo11.patch
└── src/
    ├── panel-oneplus-rm692e5.c
    ├── sm8450-cape-ldo11.dts
    ├── fingerprint-6.18/          # 已修复源码（无构建产物）
    ├── touchpanel_notify/         # oplus_bsp_tp_notify 源码
    └── scripts/                   # 已修复的 PR 构建脚本副本
```
