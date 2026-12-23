# OpenMOBI

**Keep your Mobi fitness equipment moving.**

[简体中文](README.md) · English

OpenMOBI is an independent app for Android, iPhone and iPad. Connect to Mobi fitness equipment over Bluetooth after the original services shut down, view live data and adjust resistance where supported. No account is required. Your workout history stays on your device.

## Download v0.3.7

| Platform | Everyday use | Requirements |
| --- | --- | --- |
| Android | [Regular APK](https://github.com/q1ngyang/open-mobifitness/releases/download/v0.3.7/OpenMOBI-0.3.7.apk) | 64-bit Android 10 or later |
| iPhone / iPad | [Regular IPA](https://github.com/q1ngyang/open-mobifitness/releases/download/v0.3.7/OpenMOBI-iOS-0.3.7-199-arm64-unsigned.ipa) | iOS / iPadOS 16 or later, arm64. [Verify, then sign locally](docs/INSTALL.md#english) |

**This is the first public iOS release. Feedback is welcome.** Please include your device, OS and equipment models when reporting issues with connections, Picture in Picture or saved workouts. Signing and equipment compatibility on physical Apple devices still need verification.

Android improves discovery when Bluetooth advertisements arrive in parts, keeps names and equipment roles more consistent, and refines the floating panel, resistance messages and narrow layouts. Export a full backup before upgrading.

[Release notes and test coverage](docs/releases/v0.3.7.md#english) · [Checksums](https://github.com/q1ngyang/open-mobifitness/releases/download/v0.3.7/SHA256SUMS.txt) · [All installers and older releases](https://github.com/q1ngyang/open-mobifitness/releases)

Choose a filename without `debug` for everyday use. Debug builds offer opt-in demos and sample data, with separate storage. Both IPAs require your own signature.

Previous Android hardware reports include V1 MB-EP ellipticals and AT-R66146. Capabilities vary by device. Treadmill support is for recording only. OpenMOBI does not start the motor or control speed or incline. [Check device support](docs/COMPATIBILITY.md#english)

## What you can do

- **Record when you want:** view readings and adjust resistance in control-only mode, then start recording when ready. Follow one of 70 built-in plans across four equipment types or create your own.
- **Share equipment, keep personal history:** local profiles have photo avatars, separate records, plans and preferences, with identity confirmation before recording.
- **Watch while you train:** use the interactive floating panel on Android. On iOS, choose Live or Expanded in Picture in Picture and restore the original workout.
- **Set your own pace:** enter frequency or heart-rate ranges for optional hints. They never adjust resistance automatically.
- **Keep your history:** today's totals, past workouts and details, plus readable CSV reports, full backups and settings transfer.
- **Use your screen comfortably:** phone, tablet and foldable-window layouts, light/dark themes and six interface languages.

## Screenshots

<img src="docs/screenshots/v030-metric-units-tablet.png" alt="v0.3.0 tablet workout: progress, six readings and one row of resistance presets" width="1000">

Actual Android v0.3.0 capture with Debug demo data. [Phones, floating panels and more screenshots](docs/SCREENSHOTS.md)

## Bluetooth trouble? Please report it

**Can't find your equipment, receive readings or change resistance? We'd like to hear from you.** In Settings → Device diagnostics, make sure Record Bluetooth packets is on. Connect and reproduce the problem, then export the log promptly.

[Open an issue](https://github.com/q1ngyang/open-mobifitness/issues/new/choose) with your equipment model, phone/tablet model, OS and app versions, and steps to reproduce. Redact logs and screenshots before sharing. Never attach a full backup or signing material. [Step-by-step help](docs/HELP.md#english) is available if you need it.

## Learn more

[Getting started](docs/USER_GUIDE.md#english) · [Workouts and estimates](docs/TRAINING.md#english) · [Privacy and permissions](docs/PRIVACY.md#english) · [Documentation](docs/README.md) · [Development](docs/DEVELOPMENT.md#english)

OpenMOBI is not affiliated with the original manufacturer. New code uses [Apache-2.0](LICENSE); rights to the original wordmark remain with its owners. See [asset credits](docs/BRANDING.md#english). Author: [q1ngyang](https://x.com/q1ngyang).
