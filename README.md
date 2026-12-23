# OpenMOBI

**让莫比健身器材继续用起来。**

简体中文 · [English](README.en.md)

OpenMOBI 是一款独立开发的 Android、iPhone 和 iPad 应用。原厂服务停止后，你仍可通过蓝牙连接器材，查看运动数据，在支持的机型上调节阻力。无需账号，运动记录保存在本机。

## 下载 v0.3.7

| 平台 | 日常使用 | 安装要求 |
| --- | --- | --- |
| Android | [下载普通版 APK](https://github.com/q1ngyang/open-mobifitness/releases/download/v0.3.7/OpenMOBI-0.3.7.apk) | Android 10 及以上，64 位 |
| iPhone / iPad | [下载普通版 IPA](https://github.com/q1ngyang/open-mobifitness/releases/download/v0.3.7/OpenMOBI-iOS-0.3.7-199-arm64-unsigned.ipa) | iOS / iPadOS 16 及以上，arm64。[先校验，再自行签名](docs/INSTALL.md) |

**iOS 版首次公开发布，欢迎反馈。** 请告诉我们你的机型、系统版本、器材型号，以及连接、画中画和保存记录时的体验。iOS 的真机自签和器材兼容性仍待验证。

Android 修复了部分蓝牙广播导致的漏扫、设备名称消失和器材误分类，优化了运动悬浮窗、调阻提示及窄屏布局。升级前建议导出完整备份。

[更新说明与验证范围](docs/releases/v0.3.7.md) · [校验文件](https://github.com/q1ngyang/open-mobifitness/releases/download/v0.3.7/SHA256SUMS.txt) · [全部安装包与旧版本](https://github.com/q1ngyang/open-mobifitness/releases)

日常使用请选择不带 `debug` 的文件。Debug 提供可选的演示设备与样例，和普通版分别保存数据。两份 IPA 都需要自行签名。

既有 Android 用户反馈包括 V1 MB-EP 椭圆机及 AT-R66146。具体能力取决于设备，跑步机仅记录，不控制启动、速度或坡度。[查看设备支持情况](docs/COMPATIBILITY.md)

## 可以做什么

- **想记再记**：仅控制模式可以看数据、调阻；需要时开始记录，也可跟随四类器材的 70 套内置方案或自定义训练。
- **一家人各自记录**：本地用户可设置照片头像，分别保存记录、方案与偏好；开始记录前确认身份。
- **边看边练**：Android 提供可操作的两级悬浮窗。iOS 用系统画中画显示实时或展开视图，点还原回到原训练。
- **按自己的节奏**：手动设置频率或心率范围，按需开启提示，不会自动调阻。
- **看见积累**：今日统计、历史记录与单次详情，支持 CSV 报告、完整备份和设置迁移。
- **适应你的屏幕**：手机、平板与折叠窗口布局，浅色／深色模式，六种界面语言。

## 界面

<img src="docs/screenshots/v030-metric-units-tablet.png" alt="v0.3.0：平板训练进度、六项运动指标与单行常用档位" width="1000">

以上为 Android v0.3.0 实际运行截图，使用 Debug 演示数据。[查看手机、悬浮窗与更多界面](docs/SCREENSHOTS.md)

## 连接异常？请告诉我们

**搜不到器材、连接后没有数据、调阻无效，都欢迎反馈。** 请到「设置 → 设备诊断」确认已开启「记录蓝牙协议报文」，再连接并复现问题，随后导出日志。

[提交问题](https://github.com/q1ngyang/open-mobifitness/issues/new/choose)时附上器材型号、手机／平板型号、系统和应用版本、复现步骤。附日志或截图前请移除个人信息，切勿上传完整备份或签名材料。不确定怎么做？[查看分步指引](docs/HELP.md)。

## 更多说明

[开始使用](docs/USER_GUIDE.md) · [训练与数据估算](docs/TRAINING.md) · [隐私与权限](docs/PRIVACY.md) · [文档目录](docs/README.md) · [参与开发](docs/DEVELOPMENT.md)

OpenMOBI 与原厂没有隶属关系。新增代码采用 [Apache-2.0](LICENSE)；原品牌字标权利归其所有者，见[素材说明](docs/BRANDING.md)。作者：[q1ngyang](https://x.com/q1ngyang)。
