# OpenMOBI

**Keep your Mobi fitness equipment moving.**

[简体中文](README.md) · English

OpenMOBI is an independent offline training app for Android, iOS and iPadOS. Connect to Mobi fitness equipment over Bluetooth after the original services shut down, view live data and adjust resistance where supported. No account is required. Your workout history stays on your device.

## Download v0.3.7

| Platform | Everyday use | Requirements |
| --- | --- | --- |
| Android | [Regular APK](https://github.com/q1ngyang/open-mobifitness/releases/download/v0.3.7/OpenMOBI-0.3.7.apk) | 64-bit Android 10 or later |
| iPhone / iPad | [Regular IPA](https://github.com/q1ngyang/open-mobifitness/releases/download/v0.3.7/OpenMOBI-iOS-0.3.7-199-arm64-unsigned.ipa) | iOS / iPadOS 16 or later, arm64. [Verify, then sign locally](docs/INSTALL.md#english) |

**First public iOS release. [Feedback is welcome](https://github.com/q1ngyang/open-mobifitness/issues/new/choose).** Please include your device, OS and equipment models when reporting issues with connections, Picture in Picture or saved workouts. Signing and equipment compatibility on physical Apple devices still need verification.

Android improves discovery when Bluetooth advertisements arrive in parts, keeps names and equipment roles more consistent, and refines the floating panel, resistance messages and narrow layouts. Export a full backup before upgrading.

[Release notes and test coverage](docs/releases/v0.3.7.md#english) · [Checksums](https://github.com/q1ngyang/open-mobifitness/releases/download/v0.3.7/SHA256SUMS.txt) · [All installers and older releases](https://github.com/q1ngyang/open-mobifitness/releases)

Choose a filename without `debug` for everyday use. Debug builds offer opt-in demos and sample data, with separate storage. Both IPAs require your own signature. To switch platforms, [transfer a full backup](docs/DATA_FORMAT.md#english) and scan for your equipment on the new device.

Previous Android hardware reports include V1 MB-EP ellipticals and AT-R66146. Capabilities vary by device. Treadmill support is for recording only. OpenMOBI does not start the motor or control speed or incline. [Check device support](docs/COMPATIBILITY.md#english)

## What you can do

- **Train freely or follow a plan.** Start in control-only mode to see readings and adjust resistance. Record when ready, pick one of 70 plans across four types of equipment or build your own.
- **Share a device.** Each profile has its own avatar, history, plans and preferences. Confirm the active profile before recording.
- **Watch while you train.** Change resistance or pause from the Android floating panel. On iPhone and iPad, choose Live or Expanded in Picture in Picture and restore the workout to use its controls.
- **Set your pace.** Set optional cadence or heart-rate alerts. These hints never change resistance.
- **Track progress.** See today’s totals, history and performance reports. Export CSV reports or a full backup.
- **Choose your layout.** Use phones, tablets and foldable screens in light or dark mode, with six interface languages.

## Workout screens

Adjust resistance on a phone in portrait or a tablet in landscape. The demo elliptical here has four custom quick levels, **4, 8, 12 and 18**. Tap Edit to choose presets within your machine’s range.

### Android

<p>
  <a href="docs/screenshots/v037-android-phone.png"><img src="docs/screenshots/v037-android-phone.png" alt="Android phone showing free training with quick levels 4, 8, 12 and 18" width="23%"></a>
  <a href="docs/screenshots/v037-android-tablet.png"><img src="docs/screenshots/v037-android-tablet.png" alt="Android tablet showing plan progress, six live readings and resistance controls" width="72%"></a>
</p>

[See Android floating panels, performance reports and more](docs/SCREENSHOTS.md#android)

### iOS and iPadOS

<p>
  <a href="docs/screenshots/v037-ios-iphone.png"><img src="docs/screenshots/v037-ios-iphone.png" alt="iPhone showing free training with quick levels 4, 8, 12 and 18" width="23%"></a>
  <a href="docs/screenshots/v037-ios-ipad.png"><img src="docs/screenshots/v037-ios-ipad.png" alt="iPad showing plan progress, six live readings, resistance controls and the Picture in Picture button" width="72%"></a>
</p>

[See iOS Picture in Picture, performance reports and more](docs/SCREENSHOTS.md#ios)

These v0.3.7 simulator screenshots use Debug demo data. Select any image to see it at full size.

## Bluetooth trouble? Please report it

**Can't find your equipment, receive readings or change resistance? We'd like to hear from you.** In Settings → Device diagnostics, make sure Record Bluetooth packets is on. Connect and reproduce the problem, then export the log promptly.

[Open an issue](https://github.com/q1ngyang/open-mobifitness/issues/new/choose) with your equipment model, phone/tablet model, OS and app versions, and steps to reproduce. Redact logs and screenshots before sharing. Never attach a full backup or signing material. [Step-by-step help](docs/HELP.md#english) is available if you need it.

## Learn more

[Getting started](docs/USER_GUIDE.md#english) · [Workouts and estimates](docs/TRAINING.md#english) · [Privacy and permissions](docs/PRIVACY.md#english) · [Documentation](docs/README.md) · [Development](docs/DEVELOPMENT.md#english)

OpenMOBI is not affiliated with the original manufacturer. New code uses [Apache-2.0](LICENSE); rights to the original wordmark remain with its owners. See [asset credits](docs/BRANDING.md#english). Author: [q1ngyang](https://x.com/q1ngyang).
