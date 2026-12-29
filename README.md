<p align="center">
  <img src="docs/assets/interesting-botch-icon.png" width="96" alt="Interesting Notch 蓝白笑脸图标">
</p>
<h1 align="center">Interesting Notch</h1>
<p align="center"><strong>歌词在流动，任务有回音。</strong></p>
<p align="center">把音乐、Codex 任务与日常状态，放进 macOS 顶部的一小块空间。</p>

<p align="center">
  <a href="https://github.com/xyzxyq/Interesting.Notch/releases/latest"><img src="https://img.shields.io/github/v/release/xyzxyq/Interesting.Notch?style=flat-square&amp;color=3979F6&amp;label=release" alt="最新版本"></a>
  <img src="https://img.shields.io/badge/macOS-14%2B-222222?style=flat-square" alt="macOS 14 或更新版本">
  <img src="https://img.shields.io/badge/Apple_Silicon-arm64-222222?style=flat-square" alt="Apple Silicon arm64">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-GPL--3.0-222222?style=flat-square" alt="GPL-3.0"></a>
</p>
<p align="center">
  <a href="https://github.com/xyzxyq/Interesting.Notch/releases/latest"><strong>下载应用</strong></a> &nbsp; / &nbsp;
  <a href="#开始使用">安装与设置</a> &nbsp; / &nbsp;
  <a href="docs/guide.md">使用指南</a> &nbsp; / &nbsp;
  <a href="https://github.com/xyzxyq/Interesting.Notch/issues">反馈问题</a>
</p>

<p align="center"><img src="docs/assets/codex-completion.gif" width="720" alt="Codex 任务运行时灵动岛化作火箭，结束时尾焰熄灭、彩带散开"></p>
<p align="center"><sub>运行时是一枚火箭，结束时留下一次轻巧的庆祝。原生组件演示，非桌面录屏。</sub></p>

## 音乐，留在视线边缘

封面、逐句歌词与昼夜日月装饰，在紧凑布局中一起呈现。展开灵动岛即可控制播放；收起后，当前歌词继续流动。

<p align="center"><img src="docs/assets/lyrics-colors.png" width="640" alt="紧凑歌词的自动配色、自选绿色与彩虹渐变效果"></p>

歌词可选自动配色、自选单色或彩虹渐变；边缘可选黑、白、彩色水波，以及涟漪、星尘、流星和光雾。开启音频响应后，支持的播放器可让动效随声音强弱变化；也可以只保留轻柔的常驻水波。

<details>
<summary><strong>看水波与流星演示</strong></summary>
<p align="center"><img src="docs/assets/music-edge.gif" width="640" alt="彩色水波和流星围绕灵动岛运动，使用模拟音乐能量"></p>
</details>

## 沉浸专注，让歌词从岛底浮现

在 **设置 → 媒体 → 沉浸专注** 开启。接通电源并播放音乐时，V 字玻璃投影持续保留；每句歌词伴随向下扩散的弧形光脉冲浮现，句末化为细小的彩色粒子。间奏时，三个纯黑粒子交错换位，轮流靠近出光口，与光晕联动。投影统一使用粒子样式，遵循系统减少动态效果与减少透明度设置。

专注模式统一显示二维呼吸聚焦图标和累计时长，隐藏其他媒体、火箭与 Codex 提醒动画；音乐播放与暂停时岛体宽度保持一致。默认全局快捷键 **⌃⌥⌘F** 切换开关，可在媒体或快捷键设置中修改；结束时保存这一段专注记录，下次从零开始计时。开启与关闭分别使用 0.42 秒淡入聚拢、0.28 秒收拢淡出，减少动态效果时改为 0.12 秒淡变。Apple Music、Spotify 和 YouTube Music 桌面客户端独立跟踪音乐，避免视频接管系统媒体后打断歌词；其他播放器的兼容边界见[使用说明](docs/immersive-focus-2026-11-05.md)，图标与快捷键记录见[本轮验证](docs/focus-controls-2026-11-06.md)，开关动画与整机实测见[性能记录](docs/focus-transition-power-2026-11-06.md)。

**3.2 新增专注统计。** 在 **设置 → 专注统计** 切换周、月和年度热力图。指向某一天可以查看时长，点按后按天筛选记录。没有媒体在播放时，也可以展开灵动岛直接开始专注或打开统计。时间记录仅保存在这台 Mac 上。[统计口径与操作](docs/focus-statistics.md)

<details>
<summary>查看年度热力图示例（模拟记录）</summary>

![专注统计年度热力图](docs/assets/review-2026-12/heatmap.png)

</details>

## 任务有进展，也有提醒

Codex 工作时，灵动岛化作火箭。需要你回答时，银蓝色小鱼会垂下来。点一下小鱼展开卡片，再点一下收起。你可以在卡片里选择答案或输入文字。使用本机队列时，正在工作的 Codex 会在下一轮收到回复。审批仍在 Codex 中完成。

<table>
<tr>
<td width="50%" valign="top">
<h3>工作中的火箭</h3>
<img src="docs/assets/codex-rocket-states.png" width="440" alt="七档火箭外观，Ultra 蓝焰与持续模式紫焰">
<p>机身保持黑色，机头与喷口带有银灰色反光。思考档位越高，尾焰越长，喷口的反光越明显。Ultra 使用蓝焰，持续模式使用更长的紫焰。最后一项任务正常完成时，尾焰熄灭，彩带散开。</p>
</td>
<td width="50%" valign="top">
<h3>上鱼了</h3>
<img src="docs/assets/codex-fish.gif" width="440" alt="有待处理请求时，银蓝小鱼轻轻摆尾，处理完后收线">
<p>仍有任务运行时，火箭与小鱼可以同时出现。清空提醒仅隐藏本地提示，不会取消任务。</p>
</td>
</tr>
</table>

交互卡片一次显示一个问题。用顶部箭头切换待办，每个问题保留独立草稿。长选项列表可以滚动，输入栏始终留在底部。默认用 **⌥⌘Return** 打开，数字键选择或取消选项，Return 确认；未选中时 Return 进入自定义输入，Shift+Return 换行。在 **设置 → 快捷方式 → 快捷键自定义** 中调整绑定。[完整快捷键说明](docs/keyboard-shortcuts.md)。

燃油图标展示**剩余额度**，不是输出速度；Plus 优先展示 5 小时额度，Pro 及以上优先展示周额度。需要完整核对的批准类请求仍在 Codex 中处理。

## 日常操作，自然接入

音量、亮度和充电提示沿用灵动岛的外形与布局；音乐控制、文件暂存、日历与摄像头预览延续上游能力。常用操作集中在顶部，按需展开。

<details>
<summary><strong>一个可选的小细节：纸飞机指针</strong></summary>
<p align="center"><img src="docs/assets/paper-plane.gif" width="560" alt="黑色折纸指针在 75% 至 175% 之间调整大小"></p>

在 **设置 → 外观 → 鼠标指针** 中开启，默认关闭。它替换普通箭头，可调大小，关闭后恢复。此实验性功能依赖私有系统接口，兼容范围、颜色冲突与恢复方式见[使用指南](docs/guide.md#纸飞机指针实验性)。

</details>

<sub>本页动效来自项目原生 SwiftUI / Canvas 组件，使用演示状态及模拟音乐能量，不代表真实任务录屏、音频响应或跨应用兼容性验证。GIF 可用 <code>./scripts/render-readme-demos.sh</code> 重建。</sub>

## 开始使用

**Apple Silicon（M 系列） · macOS 14 或更新版本。** 当前发布附件不包含 Intel 安装包。系统播放跟随取决于媒体适配器的可用性，随附适配器的最低构建版本为 macOS 15。探测失败时会临时使用 Apple Music，也可在设置中直接选择 Spotify 或 YouTube Music。

1. 从 [Releases](https://github.com/xyzxyq/Interesting.Notch/releases/latest) 下载文件名以 `-arm64.dmg` 结尾的安装包，退出旧版应用。
2. 打开 DMG，将 **Interesting Notch.app** 拖入 **Applications**，从应用程序文件夹启动。
3. 打开 **设置 → 媒体**，选择“自动跟随正在播放的应用”，按喜好开启滚动歌词与音乐边缘动效。

> 安装包使用本地开发证书签名，尚未经过 Apple Developer ID 公证。若首次打开被 macOS 阻止，请核对下载来源，再使用系统提供的“仍要打开”入口；发布页提供 `SHA256SUMS.txt` 用于校验。

3.0.7 及以后的版本支持在设置中检查更新；自动下载安装默认关闭，由你选择。3.0.6 及更早版本需手动升级一次。内部标识沿用上游，不建议与上游原版同时运行；Debug 使用独立的 Preview 标识。

### 可选：连接 Codex

从同一发布页下载文件名以 `-codex-bridge.zip` 结尾的附件，解压后在解压目录执行：

```bash
python3 scripts/codex-notch-bridge-install.py --binary ./codex-notch-bridge
```

随后在应用的媒体设置中开启 Codex 模式。附件内含 arm64 Swift 可执行文件；Python 3 仅用于安装，日常桥接通过当前用户的 LaunchAgent 独立运行。安装脚本会校验签名、试运行，并在启动失败时恢复旧配置。

桥接独立于应用更新。桥接优先使用 Codex 桌面连接。桌面连接不可用时，Swift 桥接会检查能否通过 Codex 的本机队列回复原对话。若队列不可用，卡片会提供回到 Codex 的入口。[安装、卸载与兼容性说明](docs/guide.md#codex-状态桥接)

**从 3.1.3 或更早的版本升级时，请同时更新应用和 Swift 桥接。** 新的本机任务识别与排队回复需要两者都升级到 3.2.0 或更高版本。

### 播放器与权限

| 功能 | 支持范围与使用条件 |
| :--- | :--- |
| 音乐与歌词 | Apple Music、网易云音乐通过系统播放信息同步；网易云 3.1.9 曾在本机验证。其他播放器需提供完整元数据与进度，QQ 音乐、酷狗尚未专项验证。 |
| 歌词匹配 | 本地缓存、LRCLIB、网易云与手动 LRC 导入；当前为逐句同步。匹配不准确时，用“选择或导入歌词…”预览并保存正确版本。 |
| 音频响应 | 按需申请录屏与系统录音权限；不授权仍可使用普通动效。 |
| 系统 HUD 与日常功能 | 替换音量、亮度 HUD 需要辅助功能权限；日历、摄像头等按所用功能申请。 |

[歌词纠错与缓存](docs/guide.md#歌词获取与纠错) · [权限处理](docs/guide.md#权限与签名)

## 开发与设计

使用 **Xcode 26+ / Swift 6.2+**（KeyboardShortcuts 3.1 的工具链要求），应用部署目标为 **macOS 14**；Xcode 本身需要兼容的 macOS 版本。

```bash
git clone https://github.com/xyzxyq/Interesting.Notch.git
cd Interesting.Notch
open boringNotch.xcodeproj
```

等待 Swift Package Manager 解析依赖，选择 `boringNotch` scheme，配置自己的签名身份，按 `⌘R` 运行。工程名及部分内部标识保留上游名称，以保持设置与授权兼容。

「设置 → 通用 → 智能节能」可在电池供电、系统低电量模式或设备过热时自动暂停新增动效与 Codex 提醒，保留基础功能，条件解除后恢复。默认关闭，原有偏好和待办不变。[使用说明与验证范围](docs/smart-energy.md)。

动画优化优先减少重复计算、无效唤醒与互相竞争的过渡。3.0.14 保留现有动画帧率，减少锁屏隐藏绘制、重复状态刷新和待办扫描，并及时释放已完成交互的卡片。已有刷新策略继续适配低电量模式、屏幕休眠和“减少动态效果”。[本轮实测](docs/performance-2026-10-31-cpu.md)明确区分锁屏场景、计算基准与可见动画；**目前没有整机功耗或续航提升的测量结论。**

| 资料 | 内容 |
| :--- | :--- |
| [3.2.0 · 专注统计与交互优化](docs/releases/3.2.0.md) | 年度热力图、银蓝小鱼与卡片回复、开合动效和透明区域点击修复 |
| [3.1.3 · 效率与稳定性](docs/releases/3.1.3.md) | 更新内容简介、减少重复刷新与请求、暂存器和设置可靠性修复 |
| [3.1.2 · 启动动效与媒体设置](docs/releases/3.1.2.md) | 常规启动与重复打开动画、媒体分类和重复工作优化 |
| [3.1.1 · 专注动效与效率](docs/releases/3.1.1.md) | 专注开关动画、快捷键、灵动间奏、封面修复与歌词 CPU 优化 |
| [3.1.0 · 沉浸专注](docs/releases/3.1.0.md) | 单句玻璃歌词投影、聚焦图标与计时、音乐独占及 Apple Music 封面修复 |
| [3.0.15 · 智能节能](docs/releases/3.0.15.md) | 电池、低电量或严重热状态下自动回退基础功能；条件解除后恢复 |
| [3.0.14 · 交互提醒与后台效率](docs/releases/3.0.14.md) | 可选拉绳与小鱼、快捷键自定义、卡片材质与后台优化 |
| [3.0.13 · 启动与 CPU 优化](docs/releases/3.0.13.md) | 设置按需加载、装饰帧率调整与[实测记录](docs/performance-2026-10-23.md) |
| [Super Rocket · 3.0.12](docs/releases/3.0.12.md) | Codex 后台状态、额度与结束彩带修复；[发布验证](docs/releases/3.0.12-validation.md) |
| [Super Rocket · 3.0.11](docs/releases/3.0.11.md) | 动效打磨、燃料图标修复与[发布验证](docs/releases/3.0.11-validation.md) |
| [动效打磨与验证](docs/motion-2026-09-26.md) | 手势、过渡、滚动标题与动画生命周期的详细记录 |
| [性能优化记录](docs/performance-round2-2026-09-20.md) | 水波几何、歌词定位与后台查询；另见 [HUD 优化](docs/performance-2026-09-20.md) |
| [原生桥接](docs/native-codex-bridge.md) | Swift 桥接方案、接口及验证 |
| [更新与发布](docs/automatic-updates.md) | 签名更新通道与发布流程 |

## 贡献与致谢

Interesting Notch 基于 [TheBoredTeam/boring.notch](https://github.com/TheBoredTeam/boring.notch) 二次开发，由 [xyzxyq](https://github.com/xyzxyq) 维护。**这是独立衍生项目，不是上游或 OpenAI 的官方版本。** 安装包与更新通道独立于上游。

提交问题时，请附 macOS 版本、应用版本和复现步骤；参与开发请阅读 [CONTRIBUTING.md](CONTRIBUTING.md)。

感谢 **Boring Notch** 及其贡献者提供窗口、音乐控制、文件暂存、日历与 HUD 基础；感谢 [LyricsX / LyricsKit](https://github.com/ddddxxx/LyricsX)、[MediaRemoteAdapter](https://github.com/ungive/mediaremote-adapter) 与 [NotchDrop](https://github.com/Lakr233/NotchDrop) 的开源工作。上游原始图标由 [@maxtron95](https://github.com/maxtron95) 设计，网站由 [@himanshhhhuv](https://github.com/himanshhhhuv) 设计；本 fork 使用另行制作的蓝白笑脸图标。

本项目采用 **[GNU GPL v3](LICENSE)**。歌词相关参考与 MPL-2.0 声明见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)，其他依赖许可见 [THIRD_PARTY_LICENSES](THIRD_PARTY_LICENSES)。
