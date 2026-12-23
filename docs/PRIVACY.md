# 隐私与权限 / Privacy and permissions

[首页](../README.md) · [English](#english)

## 数据在哪里？

训练记录、方案和设置保存在本机，不需要账号，没有广告或使用统计服务。应用不会把器材注册到原厂服务器。Android 已关闭应用的系统云备份。iOS 将数据保存在应用容器中，系统设备备份由你的设置管理，诊断日志目录单独排除。请主动导出完整备份。卸载会清除应用数据。

称呼、可选体重、头像、个人方案、收藏和显示设置也保存在本机。Android 会保存悬浮窗的位置。iOS 画中画的位置由系统管理。头像通过系统图片选择器读取，只保留私有目录中的 512×512 JPEG，不保留外部图片路径或原图元数据。完整备份包含所有保留用户及其个人数据；仅本机共用设置可以选择是否附带。恢复默认不覆盖已有用户资料和个人设置。

常用设备的标识（Android 蓝牙地址或 iOS 本机外设标识）和备注属于本机共用设置。备份不包含系统权限或蓝牙配对凭据，恢复设备后仍须手动连接。默认移除用户保留历史；明确选择并确认删除数据后，只删除本机仍属于该用户的数据。已另存的备份文件由你自行管理。

## 什么时候联网？

只有你检查更新、打开项目主页或提交问题时才访问 GitHub；作者链接会打开 X。网站会收到正常的访问请求信息，但 App 不会自动上传运动记录、设备标识或日志。网络不可用不会影响本地训练。

## 为什么需要权限？

- **附近设备／蓝牙**：搜索、连接健身器材与心率设备。
- **Android 10–11 的位置权限和定位开关**：这些系统版本的蓝牙搜索要求；应用不采集地理位置。
- **iOS 蓝牙后台模式、画中画与通知** 用于接收已连接器材的数据、在其他应用上显示仪表以及返回训练。画中画会在应用外显示所选读数，可能包括心率。按需移除指标或关闭小窗。
- **Android 悬浮窗**：在其他应用上显示运动信息和控制按钮，不读取其他应用画面。可在设置中关闭。
- **Android 通知与前台服务**：保持设备连接，并显示训练状态。
- **Android 训练期间的唤醒锁**：帮助后台计时与阶段调度。运动页可见时保持屏幕常亮。

文件导出和导入均使用系统文件选择器，由你决定文件位置。

## 诊断日志记录什么？

诊断信息依平台而异，可能包含连接状态、设备服务与能力、型号、固件、错误、应用与系统版本。不会包含完整训练历史，也不直接记录蓝牙地址、序列号或设备名称；蓝牙地址会做文本脱敏。

「记录蓝牙协议报文」默认开启，保留你已明确关闭的选择。报文可能含实时运动、控制及心率数值。**分享前请检查文件内容**，日志不会自动上传，也不采集系统 logcat。

| 内容 | 本机保留 | 导出范围 |
| --- | --- | --- |
| 应用事件 | 最多 48 小时、64 KiB | 最近 24 小时 |
| 蓝牙报文 | 最多 30 分钟、32 KiB | 最近 30 分钟 |
| 完整诊断文件 | 按需导出 | 小于 128 KiB |

写入、启动或导出时清理过期内容。关闭报文开关会停止新增报文；已有内容到期删除，也可在「设置 → 设备诊断」手动清除。清日志不会删除运动记录。体重和估算参数保存在用户档案及完整备份中；每条运动记录仍保留其当时使用的估算参数与来源，更正记录归属不改这些历史值。

## English

### Where is my data?

Workouts, plans and preferences stay on your device. There is no account, advertising or usage analytics service, and no equipment registration with the original servers. Android app cloud backup is disabled. On iOS, data lives in the app container and device backups depend on your settings. The iOS diagnostic log directory is excluded from backup. Export your own full backup. Uninstalling removes local app data.

Names, optional weight, avatars, personal plans, favorites and display preferences stay on the device. Android saves floating panel positions. On iOS, the system manages the Picture in Picture window position. The system image picker grants access to the chosen photo; the app keeps a private 512×512 JPEG, without the external path or original image metadata. Full backups include all retained profiles and their personal data; shared device settings are optional. Existing profile/preference overwrite is off by default during restore.

Saved-device identifiers (Bluetooth addresses on Android, local peripheral identifiers on iOS) and notes are shared settings. Backups exclude system permissions and Bluetooth pairing credentials. Restored devices require a manual connection. Removing a profile preserves history by default; explicitly confirmed data deletion affects only local data still owned by that profile. Separately saved backups remain under your control.

### When does the app go online?

GitHub is used when you check for updates, open the project page or submit an issue. The author link opens X. These sites receive normal request information, but the app does not automatically upload workouts, equipment identifiers or logs. Offline training continues when the network is unavailable.

### Why these permissions?

- **Nearby devices/Bluetooth:** discover and connect fitness equipment and heart-rate accessories.
- **Location permission and location switch on Android 10–11:** required by those Android versions for Bluetooth scanning; the app does not collect geographic location.
- **iOS background Bluetooth, Picture in Picture and notifications** support connected equipment readings, the system dashboard and a return to training. Selected readings, including heart rate, can be visible outside the app. Remove a metric or close the window when needed.
- **Android display over other apps** lets you show workout readings and controls without reading other apps' screens. You can disable it in settings.
- **Android notifications and foreground service** help maintain connections and show workout status.
- **Android wake locks** support background timing and stage scheduling. The visible workout screen stays awake.

Imports and exports use the system file picker; you choose where files go.

### What do diagnostic logs contain?

Diagnostic details vary by platform and may include connection state, services, capabilities, model, firmware, errors, and app and OS versions. They do not include complete workout history or directly record Bluetooth addresses, serial numbers or device names. Bluetooth addresses are redacted from text.

Record Bluetooth packets defaults to on and preserves an explicit choice to turn it off. Packets may contain live movement, control and heart-rate values. **Review files before sharing.** Logs are never uploaded automatically; system logcat is not collected.

| Content | Local retention | Export range |
| --- | --- | --- |
| App events | Up to 48 hours and 64 KiB | Last 24 hours |
| Bluetooth packets | Up to 30 minutes and 32 KiB | Last 30 minutes |
| Complete diagnostic export | Created on request | Under 128 KiB |

Expired entries are cleared during startup, writes or export. Turning packet recording off stops new entries; existing entries expire or can be cleared in Settings → Device diagnostics. Clearing logs does not delete workouts. Weight and estimate settings are stored in profiles and full backups. Each workout retains the parameters and sources used for that session; correcting its owner does not rewrite those historical values.
