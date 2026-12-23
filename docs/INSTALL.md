# 安装、校验与自签 / Installation and signing

[首页](../README.md) · [English](#english) · [v0.3.7 下载页](https://github.com/q1ngyang/open-mobifitness/releases/tag/v0.3.7)

## 选择安装包

日常使用选普通版。需要演示器材或样例记录时选 Debug，安装后到「设备」主动开启演示。普通版和 Debug 的数据相互独立。切换应用前请先断开器材。

| 平台 | 普通版 | Debug |
| --- | --- | --- |
| Android 10+，64 位 | `OpenMOBI-0.3.7.apk` | `OpenMOBI-0.3.7-debug.apk` |
| iOS / iPadOS 16+，arm64 | `OpenMOBI-iOS-0.3.7-199-arm64-unsigned.ipa` | `OpenMOBI-iOS-0.3.7-199-arm64-debug-unsigned.ipa` |

在同一发布页下载 `SHA256SUMS.txt`。**先校验原文件，再安装或签名。** 在下载目录运行下列命令之一，把 `FILE` 换成实际文件名，核对与清单同名行的 SHA-256。若不一致，请停止安装并重新下载。

| 系统 | 命令 |
| --- | --- |
| Windows PowerShell | `Get-FileHash -Algorithm SHA256 -LiteralPath "FILE"` |
| macOS | `shasum -a 256 "FILE"` |
| Linux | `sha256sum "FILE"` |

## Android

用系统安装器打开 APK。更新时沿用同一版本类型和签名，直接覆盖安装。若提示签名冲突，先保留原应用和数据，确认普通版、Debug 版和来源是否一致。

## iPhone 和 iPad

**iOS 版首次公开发布，欢迎[反馈](HELP.md)。** 两份 IPA 均为未签名真机包，需要用自己的签名身份安装。首次发布尚未在真实 Apple 设备上完成自签安装、升级和器材长测。

1. 保留下载的原件，用可信的本地签名工具打开 IPA 副本。选用自己的开发签名身份和适用于目标设备、团队及应用标识的描述文件。
2. 包内普通版标识为 `org.openmobifitness.ios`，Debug 为 `org.openmobifitness.ios.debug`。若工具需要改用你名下的标识，给两个版本分配不同的标识，记下实际标识与团队，后续更新沿用。
3. 对 `Payload/OpenMOBI.app` 重新签名，保留蓝牙用途说明、蓝牙中央设备和音频后台声明。签名后的文件摘要会改变。验证签名并安装，按系统提示完成设备上的开发者模式或信任设置。
4. 断开电脑并从主屏幕启动。首次连接请允许蓝牙访问。签名到期时，用原团队和标识续签覆盖。请勿向项目提交开发证书、私钥、描述文件或账号信息。

## 备份、迁移与回退

更新、切换平台或更换签名身份前，到「设置 → 数据管理」导出完整 ZIP，另存至应用目录之外。保留原安装包。导入时先看预览，导入后核对用户、运动次数、最近一条详情与方案。跨平台后重新搜索器材。统计 CSV 仅供阅读。

卸载可能清除本机历史。换团队或应用标识可能无法访问原数据。需要回退时另存新记录，先在独立环境确认旧版可读取备份，避免直接使用旧版打开新库。[Android 上一版](https://github.com/q1ngyang/open-mobifitness/releases/tag/v0.3.6) · [数据格式](DATA_FORMAT.md)

## English

[Download v0.3.7](https://github.com/q1ngyang/open-mobifitness/releases/tag/v0.3.7). Use the regular package for daily workouts or Debug for opt-in demos and sample history under Devices. Each edition stores its data separately. Disconnect equipment before switching apps.

**Verify the untouched download first.** Choose the APK or IPA from the table above. Download `SHA256SUMS.txt` from the same release. Use the command for your OS above, replacing `FILE` with your filename. Compare the SHA-256 with the matching line. Stop if it differs.

### Android

Open the APK with the system installer on 64-bit Android 10 or later. Upgrade in place with the same edition and signer. If signatures conflict, keep the original installation and check the source and edition first.

### iPhone and iPad

**This is our first public iOS release. [Feedback is welcome](HELP.md#english).** Both IPAs are unsigned arm64 device builds for iOS / iPadOS 16 or later. Signing, in-place upgrades and long equipment sessions on physical Apple devices remain unverified.

1. Keep the original and open a copy in a trusted local signing tool. Use your own development identity and a provisioning profile matching your device, team and app identifier.
2. The regular bundle ID is `org.openmobifitness.ios`. Debug uses `org.openmobifitness.ios.debug`. If your tool assigns IDs under your team, keep the two IDs distinct. Record the team and actual identifiers for future updates.
3. Sign `Payload/OpenMOBI.app` with the Bluetooth usage description and the bluetooth-central and audio background modes intact. Signing changes the checksum. Verify the signature, install and follow any device prompts for Developer Mode or trust.
4. Disconnect the computer and launch from the Home Screen. Allow Bluetooth when connecting. Renew an expiring signature with the same team and identifier. Never share certificates, keys, profiles or account information in a report.

### Backups, transfer and rollback

Before upgrading or changing platforms or signing identities, export a full ZIP under Settings → Data management and keep it outside the app. Keep your original installer. Preview imports and check profiles, workout counts, recent details and plans afterwards. Scan again after changing platforms. The statistics CSV is for reading only.

Uninstalling can erase local history. Changing teams or identifiers may leave old data inaccessible. Save new records separately before rolling back and check backup compatibility in an isolated installation first. [Previous Android release](https://github.com/q1ngyang/open-mobifitness/releases/tag/v0.3.6) · [Data formats](DATA_FORMAT.md#english)
