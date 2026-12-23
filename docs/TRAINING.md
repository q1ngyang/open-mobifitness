# 训练与数据说明 / Workouts and readings

[首页](../README.md) · [English](#english)

## 仅控制与记录

首页「仅控制」用于实时看数和调阻，不计记录时长、不创建历史。手机竖屏默认用两列显示即时指标，宽屏可同屏显示六项。椭圆机／单车的自由记录默认显示频率、心率、距离和热量。自选指标仍按器材保存，多于四项时可翻页。

「开始记录」保留当前连接和档位，从零累计本次记录；「结束保存」后打开本次运动详情。暂停或断连时停止累计，重连后须主动继续。首页「今日已记录」统计当前用户已保存的记录，并标明演示次数。个人频率／心率提示需要手动设置并启用，仅提示范围，不改变阻力或推荐训练。

## 计划完成后

最后一个阶段达到目标时，记录和自动调阻暂停，显示“结束并查看详情”和“继续运动”两个选择。等待选择的时间不计入记录。继续运动保留同一次记录和原方案，改为手动控制；详情分别显示计划时长和追加时长。

保存失败会保留暂停记录并允许重试；退出应用后，待选择的完成状态也会恢复。暂停记录不会停止器材电机。

## 选择训练方案

内置四类器材共 70 套离线方案，包含热身、恢复、稳态、耐力、渐进和多种间歇训练。可以搜索、按时长等条件筛选、收藏，或复制后修改。它们是 OpenMOBI 制作的方案，不是已停服的官方在线课程。

| 方案示例 | 时长 | 安排 |
| --- | --- | --- |
| 轻度训练 | 20 分钟 | 热身 5 分钟，低阻力 10 分钟，冷身 5 分钟 |
| 中度训练 | 30 分钟 | 热身 5 分钟，持续训练 20 分钟，冷身 5 分钟 |
| 有氧进阶 | 40 分钟 | 10% → 35% → 50% → 60% → 45% → 10%，每段分别 5／5／10／10／5／5 分钟 |
| HIIT 递进 | 30 分钟 | 热身与冷身各 5 分钟，中间 10 组「工作 1 分钟＋恢复 1 分钟」；工作段目标逐步变化 |
| HIIT 长间歇 | 40 分钟 | 热身后进入较长工作段，每组 3 分钟工作、2 分钟恢复，最后降低阻力冷身 |

阻力百分比按官方 App 的方式计算：`档位 ÷ 最高档位 × 100%`，显示时四舍五入。24 档设备的 1 档是 4%、12 档是 50%。方案会换算到器材支持的实际档位，并保留最低档；这不是心率或个人运动强度百分比。

方案中的热量只作参考。例如 40 分钟有氧进阶以 70 kg、平均 6–8 MET 估算约 294–392 kcal，不能保证每个人消耗 300–400 kcal。实际记录不会为了符合这个参考值而提高热量。可以按体感调低阻力、暂停或复制修改方案。

## 哪些指标可以显示？

在「显示设置」中选择指标并排序，每种器材单独保存。主运动页最多选择 12 项。[Android 悬浮窗](SCREENSHOTS.md#android)的小窗和大窗分别最多显示 2 项和 6 项。[iOS 画中画](SCREENSHOTS.md#ios)的「实时」和「展开」也分别最多显示 2 项和 6 项。

椭圆机提供通用项、频率、阻力、功率、速度及可用的坡度；划船机提供桨频、桨数、拉力、配速等；跑步机提供速度、坡度、步频、步幅等。跳绳和哑铃有各自的次数／重量项目。切换器材会切换对应配置；旧设置会先过滤不适用指标。

能否显示取决于器材有没有对应数据。缺失显示 `—`；`≈` 表示估算，不是传感器实测。

| 指标 | 主要来源 |
| --- | --- |
| 时长 | 本地有效训练时间；暂停与断连暂停不累计 |
| 频率 | 器材反馈，按类型使用 rpm／spm |
| 阻力 | 器材回报的档位，不把尚未确认的请求当成当前档位 |
| 心率 | 器材或独立蓝牙心率设备；有新数据时优先使用独立设备，过期数据不继续显示 |
| 功率 | 支持的 V2／FTMS 设备上报，或 V1／V2 脉冲模式／HuanTong 的原厂模型估算 |
| 距离、速度 | 设备读数；缺少距离时可能由速度积分估算，旧 V1 使用原厂虚拟速度模型 |
| 热量 | 优先设备累计值；其次为官方划船模型或 V1／V2 脉冲／HuanTong 的功率＋体重模型，其他设备使用体重＋MET 备用估算 |
| 桨数、步频、步幅、坡度、拉力 | 仅显示已支持且数据可用的字段；未知机型不套用其他型号的换算 |

旧 V1 椭圆机的速度为 `rpm ÷ 2.68 ÷ 4` km/h，单车不除以 4。它是虚拟运动距离，并非实际向前移动的距离。依靠距离／桨数结束的阶段需要有效的累计计数，不能只靠旧速度持续积分。AT-R 子型 1 使用设备转数换算虚拟距离，仍标明估算；停止上报后不追加虚拟距离。

## 为什么功率、热量可能与体感不同？

V1 功率采用官方旧版的数学模型，不是功率计读数，部分高档位会算出较高结果。已知 V1 的热量按功率和体重累计，MET 不影响这一路径；其他无热量读数的器材才用固定 MET 估算。

点击「设置」顶部当前用户卡的编辑按钮填写体重。新参数从下一次训练生效；旧记录不会重新计算。未填体重时按 70 kg 估算并标明来源，备用 MET 默认为 5。要和官方 App 比较，需要相同体重、实际档位与频率，单看一个瞬间不容易判断。

详细公式与复核依据见[算法说明](ALGORITHM_AUDIT.md)。尚未完成仪器功率标定或个人热量测量。

## English

### Control only and recording

Control only shows live readings and resistance controls without recording time or creating history. Phones in portrait show two columns of readings. A wide screen can show six readings at once. Elliptical/bike free recordings default to cadence, heart rate, distance and energy. Custom selections remain separate by machine; more than four metrics can be paged.

Start recording retains the connection and level and begins new totals. Finish and save opens the session details. Pauses and disconnections stop accumulation; reconnecting requires an explicit resume. Today's summary includes the current user's saved sessions and labels demo counts. Personal frequency/heart-rate hints require manually entered bounds and explicit activation. They neither change resistance nor recommend workouts.

### After a plan completes

At the final target, recording and automatic resistance pause. Choose to finish and view details, or continue manually in the same record. Decision time is excluded. The original plan stays attached, and details separate planned and additional duration.

A failed save preserves the paused record for retry; a pending completion choice survives app restart. Pausing recording does not stop the equipment motor.

### Choose a plan

There are 70 offline plans across four equipment types covering warm-up, recovery, steady work, endurance, progressive work and several interval formats. Search, filter by duration and other options, save favorites, or copy and edit a plan. These are OpenMOBI plans, not recovered official online courses.

| Example | Duration | Structure |
| --- | --- | --- |
| Light workout | 20 min | 5 min warm-up, 10 min low resistance, 5 min cool-down |
| Moderate workout | 30 min | 5 min warm-up, 20 min steady work, 5 min cool-down |
| Advanced aerobic | 40 min | 10% → 35% → 50% → 60% → 45% → 10%, lasting 5/5/10/10/5/5 minutes |
| Progressive HIIT | 30 min | 5 min warm-up and cool-down, with ten 1-minute work/1-minute recovery pairs; work targets vary progressively |
| Long-interval HIIT | 40 min | Warm-up, longer work intervals of 3 min with 2 min recovery, then easier work and cool-down |

Resistance percentage follows the original app: `level ÷ maximum level × 100%`, rounded for display. On 24-level equipment, level 1 is 4% and level 12 is 50%. Plan targets map to supported levels and never fall below the equipment minimum. This is not heart-rate or personal exercise-intensity percentage.

Plan energy figures are only references. The 40-minute aerobic plan assumes 70 kg and an average of 6–8 MET for roughly 294–392 kcal, not a guaranteed 300–400 kcal for everyone. Recorded energy is not increased to match this reference. Lower resistance, pause, or copy and edit a plan to suit your effort.

### Available metrics

In Display settings, select and order up to 12 workout metrics per equipment type. The [Android floating panel](SCREENSHOTS.md#android) shows up to two readings in compact mode and six when expanded. [Picture in Picture on iOS](SCREENSHOTS.md#ios) has the same limits for Live and Expanded.

Ellipticals offer common metrics, cadence, resistance, power, speed and available incline; rowers add rowing rate/count, force and pace; treadmills offer speed, incline, step rate and stride. Jump ropes and dumbbells have their own count/weight fields. Switching equipment restores its preferences; incompatible old choices are filtered.

Availability depends on equipment data. `—` means unavailable; `≈` means estimated rather than directly measured.

| Metric | Main source |
| --- | --- |
| Duration | Local active workout time; excludes pauses and disconnection pauses |
| Cadence | Equipment feedback, using rpm/spm as appropriate |
| Resistance | Reported level; unconfirmed requests are not displayed as current feedback |
| Heart rate | Equipment or a separate BLE accessory; fresh accessory readings take priority, stale values are cleared |
| Power | Supported V2/FTMS readings or the original V1/V2 pulse/HuanTong model |
| Distance/speed | Equipment readings; distance may be integrated from speed. Older V1 uses the original virtual-speed model |
| Energy | Equipment total first, then official rowing or V1/V2 pulse/HuanTong power-and-weight calculation, otherwise weight-and-MET estimation |
| Stroke/step data, stride, incline and force | Only implemented fields with available data; unknown models do not inherit another model's calibration |

Older V1 ellipticals use `rpm ÷ 2.68 ÷ 4` km/h; bikes omit the division by four. This represents virtual distance, not ground travel. Distance/stroke-ended stages require valid cumulative counters, not continued integration of stale speed. AT-R subtype 1 converts device revolutions into labeled virtual distance and stops adding it when reports cease.

### Why might power or energy feel too high?

V1 power comes from the original app's mathematical model, not a power meter. It can produce high values at high resistance. Known V1 energy uses power and body weight; MET does not affect it. Other devices without energy readings use the fixed-MET fallback.

Edit the current profile card at the top of Settings to set your weight. Changes apply to the next workout without recalculating history. Unknown weight uses a labeled 70 kg estimate; fallback MET defaults to 5. Compare with the original app using the same weight, actual level and cadence; a single moment is rarely enough.

See [calculation details](ALGORITHM_AUDIT.md#english). These estimates have not been calibrated against measured mechanical power or personal energy expenditure.
