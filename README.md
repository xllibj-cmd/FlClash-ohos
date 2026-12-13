# FlClash for HarmonyOS (2in1 PC)

## 上游项目

- 上游仓库：[https://github.com/Kepler16f/FlClash-ohos](https://github.com/Kepler16f/FlClash-ohos)（基于 `v0.9.5-ohos-4` / `b9ec8979`，源项目 [chen08209/FlClash](https://github.com/chen08209/FlClash)，遵循 GPL-3.0 协议，详见 `LICENSE`）

## 相对原项目的主要改动

1. **鸿蒙 PC（`2in1`）窗口与多形态适配**
   - 在 `ohos/entry/src/main/module.json5` 新增 `2in1` 设备类型与自由窗口最小尺寸（420×540），单 HAP 同时兼容手机、平板与鸿蒙 PC。
   - Flutter 侧新增独立的 `system.isOhosDesktop` 判定（不并入 Win/macOS 桌面内核逻辑）；在 `2in1` 下禁用移动端受限权限 `antifraudPicker` 应用选择器，保留手动包名管理。
2. **关闭拦截保活与隐藏任务栏（Dock）图标**
   - 引入双 `UIAbility` 架构（`EntryAbility` 引导 + `MainUiAbility` 以 `ATTACH_TO_STATUS_BAR_ITEM` 挂载），手机/平板端保持原主入口不变。
   - 拦截 PC 系统标题栏关闭按钮，按“退出时最小化”设置决定隐藏窗口或优雅退出；最小化时通过 `hideAbility()` / `showAbility()` 收起窗口并隐藏底部 Dock 图标，保持 VPN 代理后台持续运行。
3. **系统状态栏托盘与退出生命周期修复**
   - 基于 `statusBarManager` 新增鸿蒙 PC 状态栏托盘，提供 72×72 深/浅色自适应单色主图标、左键恢复主界面，以及右键菜单（显示主界面、启停代理、切换规则/全局/直连模式）。
   - 移除重复的自定义托盘“退出”菜单项，并修复 `system.exit()` 在鸿蒙 PC 下经原生 `AppPlugin.exitApp` 调用 `terminateSelf()`（配合 `removeMissionAfterTerminate: true`）彻底退出进程。
4. **测试与工程配置完善**
   - 补充鸿蒙 PC 托盘与退出相关 Dart 单元测试（`test/manager/ohos_tray_manager_test.dart`、`test/plugins/desktop_tray_test.dart`、`test/plugins/app_test.dart`、`test/application_test.dart`）。
   - 扩展 `.gitignore` 覆盖 HarmonyOS/Hvigor/OHPM 产物、Go/Rust 原生编译输出、本地 IDE 配置与签名凭据。
