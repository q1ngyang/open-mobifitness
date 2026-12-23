# 参与开发 / Development

[文档目录](README.md) · [English](#english)

## Android 构建与测试

需要 JDK 21、Android SDK（platforms;android-37.0、build-tools;36.0.0）。项目使用 Gradle 9.3.1、AGP 9.1.1、Kotlin 2.2.10，最低 Android 10，目标 API 37。

```sh
export JAVA_HOME=/path/to/jdk-21
export ANDROID_HOME=/path/to/android-sdk
python3 tools/check_resources.py
./tools/build.sh :core:test :app:testDebugUnitTest :app:testReleaseUnitTest :app:lintDebug :app:lintRelease :app:assembleDebug
```

设置 `DEV_TEMP_BASE` 后，构建输出和项目缓存放到该盘的 `build/projects/open-mobifitness`，尊重已有缓存与临时目录设置。未设置时使用 Gradle 默认输出位置。

Debug 包名为 `org.openmobifitness.app.debug`，含演示设备，和普通版 `org.openmobifitness.app` 共存。只发布 arm64-v8a 与 x86_64。请使用模拟器或专用测试设备执行 instrumentation；测试会创建、修改和清理测试应用的数据。

```sh
adb shell appops set org.openmobifitness.app.debug SYSTEM_ALERT_WINDOW allow
./tools/build.sh :app:connectedDebugAndroidTest
```

测试覆盖协议、调阻反馈、训练阶段、导入事务、数据迁移、统计、悬浮窗及响应式界面。模拟测试不证明真实蓝牙链路、器材电机、人体热量估算或厂商后台策略正确。

V0.2.0 的窗口、字体、语言和主题覆盖见[验证记录](V020_VALIDATION.md#界面与实际操作)。`V020ExperienceTest` 检查仅控制与记录切换、分页指标、单行累计数值、键盘操作和备份预览；`V020OverlayTest` 使用真实悬浮窗口进行拖动、旋转和模式切换。截图必须逐张阅读，不能只依据测试断言判断外观。

耗时测试需要显式参数，普通 instrumentation 不会自动执行。先将测试备份复制到专用模拟器的 Downloads，再分别运行；长时测试使用 Debug 合成读数，不建立真实 GATT 链路。

请在专用测试环境中运行上面的设备测试和下面的两项显式测试。保留升级前后的用户、记录、采样与方案摘要。实际回看连接、运动仪表、悬浮窗、保存与导入画面，分开记录模拟器和真机结果。

```sh
adb shell am instrument -w -e class org.openmobifitness.app.V020BackupUiTest -e large_backup v020-large.zip org.openmobifitness.app.debug.test/androidx.test.runner.AndroidJUnitRunner
adb shell am instrument -w -e class org.openmobifitness.app.V020BackgroundTest -e soak_ms 3600000 org.openmobifitness.app.debug.test/androidx.test.runner.AndroidJUnitRunner
```

### iOS 与 iPadOS

`ios/OpenMOBI` 是 SwiftUI 通用应用。`ios/Protocol` 独立构建 Kotlin Multiplatform 静态框架，复用 `core` 下的协议实现。Android 构建不依赖 Xcode。可设置 `DEV_TEMP_BASE` 后用 `./tools/build.sh -p ios/Protocol jvmTest` 运行协议回归。

在 Apple Silicon Mac 上使用 Xcode、iOS 27.1 以上 SDK、JDK 21 和 Python 3。部署下限为 16.0。[构建脚本](../ios/build.sh)要求在外置卷 `/Volumes/<卷名>/Developer/OpenMOBI` 下构建。将该目录设置为 `DEV_TEMP_BASE`，在 `work/open-mobifitness` 中检出代码。将本机硬件 UUID 和外置卷 UUID 分别配置为本地变量 `OPENMOBI_HOST_UUID` 和 `OPENMOBI_VOLUME_UUID`。用 `test-数字` 标识 `OPENMOBI_BATCH`，用输入清单的 64 位小写 SHA-256 十六进制串标识 `OPENMOBI_SOURCE`。不要把机器标识、签名配置或输入清单提交到仓库。

```sh
./ios/build.sh check
./ios/build.sh test "$SIMULATOR_UDID"
./ios/build.sh plain "$SIMULATOR_UDID"
./ios/build.sh device
./ios/build.sh ordinary
```

`test` 运行 Debug 基础套件，`plain` 运行 Release 入口和重启测试。使用无个人数据的测试模拟器，勿覆盖已有普通版。按需单独复测 `feedback`、`autopip`、`tilepip` 等场景。测试结束后关闭自己启动的设备。

`device` 生成未签名 Debug IPA，`ordinary` 构建并检查 Release 真机应用。正式包使用 `build/projects/open-mobifitness/xcode/DerivedData/$OPENMOBI_BATCH-ordinary/Build/Products/Release-iphoneos/OpenMOBI.app`。在外置盘新建空目录，复制为 `Payload/OpenMOBI.app`，仅对副本中的可执行文件运行 `xcrun strip -S`，核对架构、UUID 和依赖后压缩整个 Payload 目录。只在临时副本上检验可签性。核对四份安装包及其校验值，再发布。

## 双端发行

在 `app/build.gradle.kts` 中设置 Android 版本，在 `ios/OpenMOBI.xcodeproj` 中设置 iOS 的 `MARKETING_VERSION` 和 `CURRENT_PROJECT_VERSION`。双端使用相同的公开版本号，各自维护构建号。Android 发行签名从环境读取 `OPENMOBI_KEYSTORE`、`OPENMOBI_STORE_PASSWORD`、`OPENMOBI_KEY_PASSWORD`，alias 为 `openmobi`。不提供时只生成未签名 release；CI 不生成替代发行密钥。

```sh
./tools/build.sh :app:assembleRelease :app:assembleDebug
```

发行前核对升级数据、单独的包名与签名、16 KiB 对齐和普通版演示入口隔离。同步分发普通与 Debug 的两种 APK、两种未签名 IPA 和一份 SHA-256 清单。保留已验证的 Debug 原文件。核对发布页附件并下载复算。详见 [v0.3.7 验证范围](releases/v0.3.7.md)。

更新检查按版本号选择：正式版本（含同版本 Debug 包）只检查较新的正式发行，alpha 版本也检查较新的预发布。更新检查只打开 GitHub 发布页，不自动下载或安装。

## 官方 DEX 对照

设备协议改动使用[可复现 oracle](../tools/protocol-oracle/README.md)和[协议验证说明](PROTOCOL_VERIFICATION.md)。期望表来自原 APK 执行结果；修改解析后先定位差异、回查有歧义的 Smali，不能让新实现自行生成自己的期望值。

## 提交内容

- 保留源码、测试、用户说明、格式／协议文档、必要许可和少量真实应用截图。
- 原 APK、完整反编译文件、密钥、私人日志、生成提示词、设计试稿、逐轮测试记录和构建产物留在本地，不提交。
- 旧开发过程目录通过 `.gitignore` 排除；新截图放 `docs/screenshots/`，需要说明测试数据。
- 面向用户的改动请同时写简体中文与英语，中文优先。应用资源还需同步其余四种语言。
- 设备适配请附型号、脱敏数据结构和测试边界，不把演示数据当作实机证明。

`core` 包含共享协议与训练模型。Android 应用在 `app`，包含 Compose 界面、蓝牙服务和悬浮窗。iOS 应用在 `ios/OpenMOBI`，包含 SwiftUI 界面、Core Bluetooth 连接与系统画中画。`ios/Protocol` 提供共享协议框架。

## English

### Android build and tests

Use JDK 21 and Android SDK packages `platforms;android-37.0` and `build-tools;36.0.0`. The project uses Gradle 9.3.1, AGP 9.1.1 and Kotlin 2.2.10, with minimum Android 10 and target API 37. The build/check commands above apply to both languages.

When `DEV_TEMP_BASE` is set, build output and project caches go under its `build/projects/open-mobifitness` directory, respecting existing cache/temp settings. Otherwise Gradle's default output paths apply.

Debug uses `org.openmobifitness.app.debug`, includes simulated equipment and coexists with regular `org.openmobifitness.app`. APKs include arm64-v8a and x86_64 only. Run instrumentation on an emulator or dedicated test device; tests create, change and clean test-app data. Grant the overlay app-op and run the instrumentation command above.

Tests cover protocols, resistance feedback, stages, import transactions, migrations, statistics, floating panels and responsive layouts. Simulation cannot validate real Bluetooth links, motors, personal energy estimates or vendor background policies.

See the [V0.2.0 validation record](V020_VALIDATION.md#english) for windows, font scales, languages and themes. `V020ExperienceTest` covers control/record transitions, metric pages, single-row totals, keyboard actions and backup previews. `V020OverlayTest` exercises actual overlay dragging, rotation and mode transitions. Read the resulting screenshots as well as checking assertions.

The explicit commands above enable the long-running backup and background tests; ordinary instrumentation skips them. Place the backup fixture in the dedicated emulator's Downloads directory first. The background test uses Debug synthetic readings without a real GATT connection.

### iOS and iPadOS

The native SwiftUI app in `ios/OpenMOBI` links the Kotlin Multiplatform static framework built separately in `ios/Protocol`. Android builds do not require Xcode. Set `DEV_TEMP_BASE` for `./tools/build.sh -p ios/Protocol jvmTest`.

Use an Apple silicon Mac with Xcode, an iOS 27.1 or newer SDK, JDK 21 and Python 3. The deployment target is 16.0. The [build script](../ios/build.sh) checks the Mac and external volume. Set `DEV_TEMP_BASE` to `/Volumes/<volume>/Developer/OpenMOBI`, check out under `work/open-mobifitness`, and set `OPENMOBI_HOST_UUID` and `OPENMOBI_VOLUME_UUID` locally. Use `test-` followed by digits for `OPENMOBI_BATCH` and the lowercase SHA-256 of your source manifest for `OPENMOBI_SOURCE`. Keep machine details and signing inputs private.

Run the commands in the iOS section above on a simulator without personal data. Use `test` for the main Debug suite and `plain` for Release entry points and relaunch. Run focused checks for layouts, PiP and window transitions separately. Shut down devices you started.

`device` packages the unsigned Debug IPA. `ordinary` builds and checks Release for devices. Copy the Release-iphoneos app from the ordinary DerivedData directory to `Payload/OpenMOBI.app` in a fresh directory on the external volume. Run `xcrun strip -S` on the copied executable, compare its UUID, architecture and dependencies, then zip the Payload directory. Check signing on a disposable copy only.

### Android and iOS releases

Set the Android version in `app/build.gradle.kts` and the iOS `MARKETING_VERSION` and `CURRENT_PROJECT_VERSION` in `ios/OpenMOBI.xcodeproj`. Match the public version across platforms and track build numbers separately. Android release signing reads `OPENMOBI_KEYSTORE`, `OPENMOBI_STORE_PASSWORD` and `OPENMOBI_KEY_PASSWORD`, using alias `openmobi`. Without them, release output is unsigned; CI never creates a replacement release key.

Verify upgrade data, identifiers, signing continuity, 16 KiB alignment and separation of demo features. Publish the regular and Debug APKs, two unsigned device IPAs and one SHA-256 manifest together. Preserve the original verified Debug files. Download and verify the public assets. See [v0.3.7 coverage](releases/v0.3.7.md#english).

Update checks follow the version number: stable versions (including matching Debug builds) see newer stable releases only; alpha versions also check newer prereleases. The checker opens GitHub's release page and does not automatically download or install.

### Original DEX comparisons

Use the [reproducible oracle](../tools/protocol-oracle/README.md) and [verification notes](PROTOCOL_VERIFICATION.md) for protocol changes. Expected values come from original APK execution. Resolve differences and check ambiguous Smali; do not generate expected values with the implementation under test.

### What belongs in Git

- Source, tests, user guides, format/protocol documentation, required licenses and a few actual app screenshots.
- Keep original APKs, complete decompilations, keys, private logs, generation prompts, design drafts, per-run test journals and build artifacts local.
- Older process directories are excluded by `.gitignore`. Put selected screenshots in `docs/screenshots/` and disclose test data.
- User-facing information needs Simplified Chinese first and English support. App resource changes also need the other four languages.
- Equipment support changes should identify the model, use sanitized data structures and state test limits. Simulated data is not hardware evidence.

`core` holds shared protocols and training models. `app` contains Android Compose screens, Bluetooth services and floating panels. `ios/OpenMOBI` contains SwiftUI screens, Core Bluetooth and Picture in Picture. `ios/Protocol` provides the shared protocol framework.

## Debug 演示与 Android 测试 / Debug demos and Android tests

日常使用普通版，演示和测试使用 Debug 版；v0.3.0 检查范围见[版本验证](V030_VALIDATION.md)。个人测试必须沿用现有 Debug 密钥，不能把 CI 临时证书或卸载重装当作连续升级。保留原来的 `ANDROID_USER_HOME`／Debug keystore，安装前用 `apksigner verify --print-certs` 比较新旧 APK 的 SHA-256 证书指纹；v0.3.0 发行产物与 v0.2.0 Debug 指纹一致。手机上的实际证书仍以该设备安装包为准。发行密钥不可用时保留未签名 Release，不生成替代密钥。

1. 结束另一版的训练或仅控制状态，并断开器材及心率带，再打开 Debug。
2. 需要历史样例时进入“设备 → 演示 · Debug → 一键加载演示数据”。默认不加载；样例有 4 个档案、6 类器材、36 个完整月份及边界记录，共 780 条。点击“查看记录”仅调整历史范围，不切换当前训练用户或器材。
3. 再次加载只补缺失，沿用首次时间锚点及当地时区。样例跟随 APK，不需要下载 ZIP。清理前预览数量；精确清理清单内的演示记录，保留真实记录、其他演示和有关联数据的档案。用户自行移除的演示档案不会自动恢复。
4. 真实器材测试继续使用现有诊断流程：连接 → 仅控制观察数据与相邻档位反馈 → 短记录 → 暂停／继续 → 保存查看 → 换人 → 导出问题日志。Debug 的真实训练仍标为真实来源。首页今日统计包含当前用户已保存的记录，并标注其中的演示次数。
5. 结束并断开 Debug，再回普通版。日常数据需要复制时，由普通版导出完整备份并手动导入 Debug；两版不自动同步。v0.3.0 备份不能交给旧版 App 导入。

Android 的 `V030UiTest` 检查身份确认、暂停锁定、删除勾选、方案草稿与响应式页面；`DebugDatasetTest`／`DebugSampleStoreTest` 检查覆盖矩阵、日期、幂等、回滚、清理和正式备份往返。矩阵参数示例：

```sh
adb shell am instrument -w -e class org.openmobifitness.app.V030UiTest#matrixScreens -e case tablet1280 -e expectedColumns 3 org.openmobifitness.app.debug.test/androidx.test.runner.AndroidJUnitRunner
```

Use the regular app for daily workouts and Debug for demos and testing; see the [v0.3.0 validation scope](V030_VALIDATION.md#english). Preserve the existing Debug signing key and compare certificate SHA-256 fingerprints before an in-place update. CI output is not necessarily signed with the personal test key. Never substitute reinstalling or a newly generated key for an upgrade test.

Use **Devices → Demo · Debug → Load built-in demo data** for the explicit 780-record, four-profile, six-equipment dataset. Repeated loads preserve its original anchor/time zone and fill missing data only. Viewing history changes filters, not the active user or equipment. Cleanup previews exact manifest records; real workouts and unrelated demos survive, and profiles with other references are retained. User-removed profiles are not revived. Samples are bundled only with Debug; no extra ZIP is needed.

For physical checks, disconnect the other variant, connect in control-only mode, verify an adjacent resistance level, record briefly, pause/resume, save/review, switch users, and export diagnostics for issues. Real equipment recordings remain real in Debug. Today's totals include the current user's saved records and label any included demo workouts. Finish and disconnect before returning to the regular app. Backups are copied manually; v0.3.0 backups require a compatible new app.
