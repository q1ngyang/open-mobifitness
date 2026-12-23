# 开始使用 / Getting started

[首页](../README.md) · [English](#english)

## 安装与连接

1. 在[下载页](https://github.com/q1ngyang/open-mobifitness/releases/latest)选择不带 `debug` 的普通版。Android 10 及以上的 64 位设备使用 APK。iPhone 和 iPad 从系统 16 起支持，下载 IPA 后按[校验和自签步骤](INSTALL.md)安装。
2. 关闭官方 App 或其他正在连接器材的应用，唤醒器材，并打开手机／平板的蓝牙。
3. 在 OpenMOBI「设备」页搜索并连接，允许系统提示的蓝牙权限。Android 10–11 还需要位置权限及系统定位开关；App 不记录位置。
4. 连接后轻踩几秒，确认频率、当前阻力有反馈，再试着升降一档。若没有反馈，先看[连接帮助](HELP.md)。

普通版、Debug 版与官方 App 可以共存，但请让器材一次只连接一个应用。Debug 版包含演示设备，不能用它的演示结果判断真实器材是否兼容。

## 本地用户

点击顶栏称呼添加或切换用户，可选择照片头像。每人分别保存记录、方案、收藏、显示偏好与身体参数，默认每次开始记录前确认身份；记录中和暂停时不能换人。到「设置 → 本机用户」管理档案，移除默认保留历史，删除数据需另行勾选不可恢复确认。从早期单用户 Android 版本升级后，旧记录保留为“历史未分配”，可预览后认领。

## 仅控制或开始记录

连接后，在首页自由运动卡片选择「仅控制」，可以查看实时指标，在支持的器材上调阻。这个模式不保存记录，今日统计也不会增加。需要保存时点「开始记录」，保留当前连接和档位，从新的计数基准开始。结束保存后显示完成报告，关闭报告返回首页；设备连接保留，记录可在「记录」页查看。

不再使用时，点击运动页底部的「退出」即可断开器材及心率配件并回到首页，不生成记录。

一台主运动器材可以另接一台心率配件。「设备」页保留连接成功的常用设备，可加备注或移除；点设备后才会连接，不自动套用上次档位。断连会暂停记录，重连后确认读数，再主动继续。

在支持调阻的器材上，点阻力区「常用档位」旁的「编辑」，可为当前设备保存最多四个档位。[双端截图](SCREENSHOTS.md)使用 4、8、12、18 档，实际可选范围由器材决定。编辑并保存不会立即调阻。没有档位回报的设备会明确标为设定值；待确认请求与实际阻力分开显示。

## 开始一次训练

- 在「训练」页选择自由运动，或按器材搜索 70 套内置方案。同类方案相邻排列，按强度或时长递进；可按收藏筛选，也可以添加自己的训练。椭圆机、单车、划船机与跑步机提供对应编辑项，方案详情会明确提示未连接或器材不匹配。
- 运动中用加减按钮或滑块调阻。跟随方案时，手动调阻会退出自动模式，之后可以重新打开「自动调阻」。
- 档位以器材反馈为准。百分比是当前档位除以最高档位，例如 24 档器材的 12 档是 50%，不是个人运动强度的百分比。
- 点击「显示设置」挑选运动指标；部分指标需要器材提供数据，没有数据时显示 `—`。
- 方案训练或自由记录点击「结束并保存」后可查看本次详情，关闭后返回首页。从「记录」打开详情时，返回仍回到记录列表。暂停和结束只管理 App 内的训练，**不等于让器材停机**。

## 一边看视频，一边运动

**Android** 到「设置 → 悬浮窗」允许显示在其他应用上层。悬浮功能与自动显示默认开启，可以在这里关闭。

仅控制或记录时切到桌面或其他应用会显示小窗；点小窗展开控制面板，可调阻、暂停或返回运动页。拖动面板可移动位置，横屏和竖屏分别记住相对位置；可在悬浮设置恢复默认位置。运动页、小窗和大窗的指标在「设置 → 显示内容」分别选择。

**iOS / iPadOS** 在「设置 → 画中画」或运动页气泡里选择「实时」或「展开」。连接并记录中，系统允许自动画中画时，切出应用会按上次的模式显示。手动开启后仍需上划或按主屏幕按钮离开应用。点系统还原按钮回到原训练，关闭小窗只停止展示。调阻、暂停和结束请回到应用内操作。

## 可选的方案提示

创建或编辑方案时，分别填写默认频率和心率上下限；上下限可以只填一侧，每个阶段可分别继承、自定义或关闭。新增恢复／放松阶段默认关闭提示，频率单位随器材变化。提示音、震动可以分别开启，训练中可以本次静音，视觉范围提示仍保留。暂停记录、断连、缺测或退出时停止提示。

提示只比较你填写的范围，不推算个人区间、不评价训练效果，也不自动调阻。旧版全局提示会归档，可在编辑方案时主动导入，不会自动套用到训练。

## 查看记录与备份

- 首页「今日已记录」统计当前用户今天已保存的训练；包含演示记录时会显示演示次数说明，其他用户和未保存的运动不会计入。点它可进入记录。
- 「记录」默认展示周概览，可按用户、设备、来源筛选和搜索，并切换月／年趋势。查看其他人的记录不会切换当前训练用户。列表默认显示本月及之前五个月，较早的记录在「全部记录」按年／月查找。
- 点击记录查看时长、热量、距离，以及按同类指标分组的均值／极值；默认展示有数据的功率折线图。内容取决于器材提供的数据，缺测不补零、不跨缺测区间连线。
- 运动表现和阻力折线图下方的统计一致：平均阻力保留一位小数，最大／最低为整数档位，旁边显示整数百分比。百分比使用该次记录保存的设备档位范围；缺少范围的旧记录不推算百分比。
- 从「记录」页的更多菜单选择「导出统计 CSV」适合用表格软件查看；它不是备份文件，不能重新导入。
- 换设备或重装前，到「设置 → 数据管理 → 导出完整备份」。备份包含全部保留的用户、头像、个人设置、方案及记录。在新设备同一页面选择「导入文件」，预览后确认；已有档案与个人设置默认不覆盖，共享偏好按所选组恢复。重复记录跳过，内容冲突则取消导入。Android 和 iOS 之间也可以转移[完整备份](DATA_FORMAT.md)。建议两端使用相同版本，导入后重新搜索并连接器材。卸载会删除 App 内数据。

热量、功率、虚拟距离上的 `≈` 表示估算。点击「设置」顶部当前用户卡的编辑按钮调整体重；具体来源见[训练说明](TRAINING.md)。

## 更新

到「设置 → 关于 → OpenMOBI」打开关于页并检查更新，或直接访问[下载页](https://github.com/q1ngyang/open-mobifitness/releases/latest)。升级前先备份，沿用原版本类型和签名身份覆盖安装。iOS 更新时请沿用原团队和实际应用标识。普通版与 Debug 版的数据不会自动互相复制。

## English

### Install and connect

1. On the [download page](https://github.com/q1ngyang/open-mobifitness/releases/latest), choose a file **without `debug`**. Use the APK for 64-bit Android 10 or later. For iOS / iPadOS 16 or later, [verify and sign the IPA](INSTALL.md#english).
2. Close the original app or any other app connected to the equipment. Wake the equipment and enable Bluetooth on your phone/tablet.
3. Search and connect on OpenMOBI's Devices tab. Allow Bluetooth permissions when prompted. Android 10–11 also requires location permission and the system location switch; OpenMOBI does not record your location.
4. Move gently for a few seconds and look for cadence and resistance readings, then try changing resistance by one level. If readings are missing, see [connection help](HELP.md#english).

The regular, Debug and original apps can coexist, but only one app should connect to the equipment at a time. Simulated equipment in the Debug app cannot confirm compatibility with real hardware.

### Local profiles

Use the header name to add or switch profiles and choose a photo avatar. Each profile keeps separate history, plans, favorites, display preferences and body parameters. Recording confirms identity by default; active and paused recordings lock it. Manage profiles in Settings → Local users. Removal preserves history by default, while deleting data requires an explicit irreversible-action acknowledgment. When upgrading from a single-profile Android version, preview and claim any unassigned legacy workouts.

### Control only or record

After connecting, choose Control only on the home card to view readings and adjust resistance on supported machines without creating history. Start recording retains the connection and level, using a new counter baseline. Finishing shows the saved report; closing it returns home while retaining device connections. The saved workout remains available in History.

When finished, tap Exit at the bottom of the workout screen to disconnect equipment and the heart-rate accessory and return home without creating a record.

Use one primary machine and an optional heart-rate accessory. Successfully connected devices appear in Devices, with optional notes and removal. Tap to connect; saved levels are never applied automatically. A disconnect pauses recording; reconnect, check the readings and resume explicitly.

Tap Edit next to Quick levels to save up to four presets for the connected machine. The [screenshots](SCREENSHOTS.md) use 4, 8, 12 and 18. Available levels depend on the machine. Editing presets does not change resistance. Devices without resistance feedback show the commanded value explicitly; pending requests stay distinct from actual feedback.

### Start a workout

- Choose Free workout or search 70 built-in plans by equipment. Related plans stay together with increasing targets or durations; filter by favorites or create your own plans. Elliptical, cycling, rowing and treadmill plans have their own editing fields; details explain disconnected or mismatched equipment.
- Use the buttons or slider to change resistance. A manual change turns off automatic resistance; you can turn Automatic mode back on.
- The current level comes from equipment feedback. The percentage is level divided by maximum level: 12 of 24 is 50%. It is not a percentage of your personal exercise intensity.
- Use Display settings to choose metrics. A metric shows `—` when the required data is unavailable.
- Finishing either a plan or a free recording shows its report; closing the report returns home. Details opened from History still return to the history list. Pause and finish manage the workout in the app; **they do not stop the equipment's motor**.

### Watch while you exercise

**iOS / iPadOS** — Choose Live or Expanded in Settings → Picture in Picture or from the workout popover. When connected and recording, switching apps can open the last selected mode if the system allows automatic PiP. After starting PiP manually, use the Home gesture or button to leave the app. Restore the window to return to the same workout. Closing the window only dismisses the display. Use the app for resistance, pause and finish.

**Android** — In Settings → Floating panel, allow display over other apps. The panel and automatic display are on by default and can be switched off here.

Going home or switching apps during control-only use or recording shows the compact panel. Tap it for resistance controls, pause and return-to-workout actions; drag to move it. Relative positions are remembered separately for portrait and landscape; reset them in Floating panel settings. Choose metrics separately for the workout screen and both panel sizes in Settings → Display settings.

### Optional plan hints

Set independent default frequency and heart-rate bounds when creating or editing a plan. Either bound may be omitted. Each stage can inherit, override or disable either range; new recovery/cooldown stages disable hints. Frequency units follow the equipment. Sound and vibration are optional; muting keeps visual range hints. Pausing, missing readings, disconnection or exiting stops alerts.

Hints compare readings with your entered range without inferring personal zones, scoring workouts or adjusting resistance. Legacy global hints are archived and can be explicitly imported into a plan; they are not applied automatically.

### History and backups

- Recorded today counts the current user's saved workouts for the current day and labels any included demo workouts. Other users and unsaved activity are excluded. Tap it to open History.
- History opens to the weekly overview. Search or filter by user, equipment and source, and switch to monthly/yearly trends. Viewing another user's history does not change the training user. The list shows this month and the previous five months; use All records for older workouts.
- Open a workout for duration, energy, distance and grouped averages/extremes. Available power is the default line chart. Missing intervals are neither filled with zero nor joined by a line.
- Performance and the resistance chart summary use the same values: average resistance has one decimal place, maximum/minimum use integer levels, and adjacent percentages are integers. Percentages use the equipment range archived with that workout; legacy records without that range do not infer a percentage.
- Choose Export summary CSV from the menu in History to create a spreadsheet report. This report cannot be imported as a backup.
- Before reinstalling or moving devices, use Settings → Data management → Export full backup. It includes all retained profiles, avatars, personal settings, plans and records. Choose Import file on the new device and review the preview. Existing profiles and personal preferences are not overwritten by default; shared settings follow your selected groups. Identical records are skipped; conflicting content cancels the import. You can also transfer a [full backup](DATA_FORMAT.md#english) between Android and iOS. Use the same app version on both devices when possible, then scan and reconnect after import. Uninstalling removes local app data.

`≈` marks estimated energy, power or virtual distance. Edit the current profile card at the top of Settings to adjust weight; see [workout notes](TRAINING.md#english) for data sources.

### Updates

Open the OpenMOBI row under Settings → About to check for updates, or visit the [download page](https://github.com/q1ngyang/open-mobifitness/releases/latest). Back up before upgrading. Keep the same edition and signing identity. On iOS, reuse your team and actual bundle ID. The regular and Debug apps do not copy data between each other automatically.
