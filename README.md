# OpenMOBI

**让莫比健身器材继续用起来。**

简体中文 · [English](README.en.md)

OpenMOBI 是一款支持 Android、iOS 和 iPadOS 的独立离线训练应用。原厂服务停止后，你仍可通过蓝牙连接器材，查看运动数据，在支持的机型上调节阻力。无需账号，运动记录保存在本机。

## 下载 v0.3.7

| 平台 | 日常使用 | 安装要求 |
| --- | --- | --- |
| Android | [下载普通版 APK](https://github.com/q1ngyang/open-mobifitness/releases/download/v0.3.7/OpenMOBI-0.3.7.apk) | Android 10 及以上，64 位 |
| iPhone / iPad | [下载普通版 IPA](https://github.com/q1ngyang/open-mobifitness/releases/download/v0.3.7/OpenMOBI-iOS-0.3.7-199-arm64-unsigned.ipa) | iOS / iPadOS 16 及以上，arm64。[先校验，再自行签名](docs/INSTALL.md) |

**iOS 版首次公开发布，欢迎[反馈](https://github.com/q1ngyang/open-mobifitness/issues/new/choose)。** 请告诉我们你的机型、系统版本、器材型号，以及连接、画中画和保存记录时的体验。iOS 的真机自签和器材兼容性仍待验证。

Android 修复了部分蓝牙广播导致的漏扫、设备名称消失和器材误分类，优化了运动悬浮窗、调阻提示及窄屏布局。升级前建议导出完整备份。

[更新说明与验证范围](docs/releases/v0.3.7.md) · [校验文件](https://github.com/q1ngyang/open-mobifitness/releases/download/v0.3.7/SHA256SUMS.txt) · [全部安装包与旧版本](https://github.com/q1ngyang/open-mobifitness/releases)

日常使用请选择不带 `debug` 的文件。Debug 提供可选的演示设备与样例，和普通版分别保存数据。两份 IPA 都需要自行签名。换平台时可[导出和导入完整备份](docs/DATA_FORMAT.md)，在新设备上重新搜索器材。

既有 Android 用户反馈包括 V1 MB-EP 椭圆机及 AT-R66146。具体能力取决于设备，跑步机仅记录，不控制启动、速度或坡度。[查看设备支持情况](docs/COMPATIBILITY.md)

## 可以做什么

- **自由运动或跟随方案**　用「仅控制」查看读数、调节阻力，想保存时再开始记录。也可以从四类器材的 70 套内置方案中选择，或自己编排训练。
- **家人共用一台设备**　每人可设置头像，单独保存记录、方案和偏好。开始记录前可确认身份。
- **边看边练**　Android 悬浮窗可直接调阻和暂停。iPhone 和 iPad 的系统画中画提供「实时」与「展开」两种视图，点还原回到原训练操作。
- **节奏提示**　自行设定频率或心率范围，提示不会自动调阻。
- **查看进步**　查看今日统计、历史趋势和单次运动表现，导出 CSV 报告或完整备份。
- **适应不同屏幕**　支持手机、平板和折叠屏布局，提供浅色、深色模式和六种界面语言。

## 训练界面

手机竖屏和平板横屏都可以在运动页调阻。下图在演示椭圆机上设置了 **4、8、12、18** 四个常用档位。点「编辑」可以按自己的器材和习惯更换。

### Android

<p>
  <a href="docs/screenshots/v037-android-phone.png"><img src="docs/screenshots/v037-android-phone.png" alt="Android 手机竖屏自由运动和常用档位 4、8、12、18" width="23%"></a>
  <a href="docs/screenshots/v037-android-tablet.png"><img src="docs/screenshots/v037-android-tablet.png" alt="Android 平板横屏训练，左侧是方案进度，右侧是六项指标和阻力控制" width="72%"></a>
</p>

[查看 Android 悬浮窗、运动表现和更多界面](docs/SCREENSHOTS.md#android)

### iOS 和 iPadOS

<p>
  <a href="docs/screenshots/v037-ios-iphone.png"><img src="docs/screenshots/v037-ios-iphone.png" alt="iPhone 竖屏自由运动和常用档位 4、8、12、18" width="23%"></a>
  <a href="docs/screenshots/v037-ios-ipad.png"><img src="docs/screenshots/v037-ios-ipad.png" alt="iPad 横屏训练，方案进度、六项指标、阻力控制和画中画入口同屏显示" width="72%"></a>
</p>

[查看 iOS 画中画、运动表现和更多界面](docs/SCREENSHOTS.md#ios)

以上为 v0.3.7 模拟器截图，使用 Debug 演示数据。点击图片可查看原图。

## 连接异常？请告诉我们

**搜不到器材、连接后没有数据、调阻无效，都欢迎反馈。** 请到「设置 → 设备诊断」确认已开启「记录蓝牙协议报文」，再连接并复现问题，随后导出日志。

[提交问题](https://github.com/q1ngyang/open-mobifitness/issues/new/choose)时附上器材型号、手机／平板型号、系统和应用版本、复现步骤。附日志或截图前请移除个人信息，切勿上传完整备份或签名材料。不确定怎么做？[查看分步指引](docs/HELP.md)。

## 更多说明

[开始使用](docs/USER_GUIDE.md) · [训练与数据估算](docs/TRAINING.md) · [隐私与权限](docs/PRIVACY.md) · [文档目录](docs/README.md) · [参与开发](docs/DEVELOPMENT.md)

OpenMOBI 与原厂没有隶属关系。新增代码采用 [Apache-2.0](LICENSE)；原品牌字标权利归其所有者，见[素材说明](docs/BRANDING.md)。作者：[q1ngyang](https://x.com/q1ngyang)。
