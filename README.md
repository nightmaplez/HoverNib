<p align="center">
  <img src="Assets/Brand/About@2x.png" width="96" alt="HoverNib">
</p>

<h1 align="center">HoverNib</h1>

<p align="center">
  原生轻量的 macOS 菜单栏屏幕标注工具。<br>
  <strong>Swift 6 · 原生 AppKit · 零第三方依赖 · 无需录屏或辅助功能权限 · 完全离线</strong>
</p>

<p align="center">
  <strong>简体中文</strong> · <a href="README.en.md">English</a>
</p>

<p align="center">
  <img src="docs/assets/demo.gif" width="840" alt="HoverNib 标注演示">
</p>

---

HoverNib 在当前桌面与全屏空间上方绘制一层透明、非激活的矢量标注浮层，适合演示、会议讲解与代码评审时随手圈画、箭头指引或输入文字，一键即可干净退回原窗口。

- **隐私优先**：直接在桌面上方绘制透明浮层，不采集屏幕画面、不监听其他应用的键盘输入、不上传任何数据，**无需录屏权限，也无需辅助功能权限**。
- **原生 macOS 体验**：基于 Swift 6、SwiftPM、AppKit、CoreGraphics、QuartzCore 与 Carbon 构建，无第三方运行时依赖。支持多屏（含负坐标原点与不同缩放）、全屏 Space、深浅色外观及系统「减少动态效果」。
- **完整中文输入法支持**：文字工具基于完整的 `NSTextView` / TextKit，原生支持中文组字、数字选词、多行粘贴与超高滚动保护。
- **界面即时中英切换**：在菜单栏随时切换简体中文与英文，切换时完整保留当前笔迹、文字草稿、撤销记录与自定义快捷键，不影响系统语言或输入法。

## 快速开始

默认按 **⌃⌥A**（或点击菜单栏笔尖图标）开始标注；再按一次 **⌃⌥A** 或按 **Esc** 清除本次笔迹并返回原应用。

点击菜单栏笔尖图标 → 打开「语言 / Language」→ 选择「简体中文」或「English」，切换立即生效并在重启后保留。

## 界面预览

<p align="center">
  <img src="docs/assets/hero.png" width="840" alt="HoverNib 透明矢量浮层与原生悬浮工具条">
  <br>
  <em>透明矢量标注浮层（画笔、填充框选与椭圆、45° 箭头、中英文字）与原生材质悬浮工具条</em>
</p>

<p align="center">
  <img src="docs/assets/shortcuts.png" width="840" alt="HoverNib 快捷键设置：深色英文与浅色简体中文对比">
  <br>
  <em>全局与 20 项标注快捷键自定义，支持深浅色原生外观与即时中英文切换</em>
</p>

## 操作与默认快捷键

| 操作 | 默认快捷键或手势 |
| --- | --- |
| 画笔、框选、箭头、文字、椭圆 | `1`、`2`、`3`、`4`、`5` |
| 画直线、正方形、正圆，或让箭头每隔 45° 吸附 | 按住 `Shift` 拖动。停住后先松 `Shift` 或先松鼠标都能保留预览；松开 `Shift` 后继续拖动超过 2 pt，画笔恢复原手绘轨迹，框选和椭圆恢复自由比例，箭头解除吸附 |
| 为框选或椭圆填充半透明底色 | 起笔时按住 `⌥`（Option） |
| 红、琥珀黄、科技蓝、翠绿、白 | `R`、`Y`、`B`、`G`、`W` |
| 调整笔宽（1–32 pt）或字号（12–96 pt） | 滚轮或触控板双指滚动；未编辑文字时也可按 `[`、`]` |
| 快速切换笔宽（非文字工具） | `6`、`7`、`8` 分别对应 2、4、8 pt |
| 暂隐笔迹 | 未编辑文字时按住空格键（`Space`），松开恢复 |
| 确认文字 | 回车或点击空白处（输入法组字期间回车先确认候选词） |
| 整笔撤销、整笔重做、清空 | `⌘Z`、`⌘⇧Z`、`C` |
| 退出 | `Esc`（编辑文字时先取消输入，再按一次退出标注） |

### 使用细节

- **共用形状按钮**：框选与椭圆共用工具条上的同一个形状按钮，选中后再次点击即可切换，也可直接按 `2` 或 `5`。从其他工具切回时保留本轮标注中最近使用的形状。
- **自动避让工具条**：拖动工具条左侧的笔尖可跨屏移动；落笔靠近工具条时，工具条自动淡出并允许笔迹穿过，抬笔后恢复。鼠标悬停按钮可查看当前快捷键。
- **原生文字与输入法**：编辑文字或组字时，字母、数字、空格和方括号交给系统输入法，滚轮仍可调字号；`⌘Z` / `⌘⇧Z` 在编辑期间仅撤销或重做当前文字，提交后按整笔处理。粘贴多行文本保留换行，超出屏幕高度时自动跟随插入点滚动并以橙色边框提示，调小字号或精简文字后即可确认。
- **开机自启**：建议先把应用移至「应用程序」，再从菜单中开启；如系统要求批准，可从「开机自启（需批准）」直接前往系统设置。

## 自定义快捷键

从菜单栏打开「快捷键设置」：

1. **全局快捷键**（上方）：直接按下字母或数字搭配 `⌃`、`⌥`、`⌘` 中至少一个修饰键的组合即可更改（可加 `⇧`）。如与其他应用冲突，原全局快捷键保持不变。
2. **标注快捷键**（下方 20 项操作）：点击操作旁的键帽，按下新的单键或组合键即可保存，工具条悬停提示会同步更新。若与其他标注操作或全局快捷键冲突则保持原键位。录制时按 `Esc` 取消，按 `⌫` 恢复单项默认，点击「恢复标注默认值」可重置全部标注键而不影响全局快捷键。

即使自定义了退出键，`Esc` 仍始终支持先取消文字编辑、再退出标注。

## 下载与安装

前往 [GitHub Releases](../../releases) 下载通用二进制包（同时支持 **Apple Silicon `arm64` 与 Intel `x86_64`**，需要 macOS 14+）：

- **`.dmg`** — 将 `HoverNib.app` 拖入「应用程序（`/Applications`）」（推荐，方便后续开启开机自启）。
- **`.zip`** — 使用 `ditto` 打包，完整保留 macOS 签名与资源属性。
- **`SHA256SUMS.txt`** — 可通过 `shasum -a 256 -c SHA256SUMS.txt` 校验文件完整性。

> **首次打开说明（开源 ad-hoc 签名，未公证）：** 预编译发行包采用 ad-hoc 签名，未经 Apple Developer ID 公证。如果首次启动被 macOS Gatekeeper 拦截，将 `HoverNib.app` 放入「应用程序」后在终端执行：
> ```sh
> xattr -cr /Applications/HoverNib.app
> ```
> 也可以在 **系统设置 → 隐私与安全性** 中点击「仍要打开」，或直接按下方说明从源码本地构建。

## 从源码构建

需要 **macOS 14+**、**Swift 6** 与 **Apple Command Line Tools**（或 Xcode）。

```sh
./Scripts/build.sh && open dist/HoverNib.app
```

构建脚本会运行 `swift Scripts/GenerateBrand.swift`、`iconutil` 与 `swift build -c release`，校验品牌资源和 `Info.plist`，完成本机架构打包与本地 ad-hoc 签名并严格验签；若验签失败会自动回滚恢复上一版。

- 本地构建默认产出宿主机 CPU 架构的 ad-hoc 签名包，未经过 Developer ID 签名或 Apple 公证。如需在另一架构 Mac 上运行，请在目标机器重新构建。
- 同一 `dist/` 目录一次只允许一个构建。若强制中断后残留发布锁，请先确认没有构建正在运行，必要时检查 `dist/.hover-build.*/previous.app`，再移除 `dist/.hover-build.lock`。

## 测试与验证

在仓库根目录执行：

```sh
Scripts/test.sh
Scripts/test.sh -c release
Scripts/test-tools.sh
Scripts/performance.sh
```

| 命令 | 覆盖范围 |
| --- | --- |
| `Scripts/test.sh` / `-c release` | Debug 与 Release 单元测试（自动为独立 Command Line Tools 配置 Swift Testing 框架搜索路径） |
| `Scripts/test-tools.sh` | 在临时副本中验证符号链接拦截、并发发布锁、验签失败回滚及运行版本校验 |
| `Scripts/performance.sh` | 发行包待机采样与 100 轮隔离开关生命周期验证 |
| `Scripts/performance.sh --stress` / `--soak` / `--full` | 300 轮压力测试、5 分钟静置、堆与泄漏诊断及平台对照 |
| `Scripts/performance.sh --live` / `--live-soak` | 真实显示器可见浮层验证（**仅在桌面空闲时运行**，检测到真实输入立即中止） |

所有测试入口与探针均放在 `Scripts/` 中，不会链接进发行包；原始诊断输出留在 `.build/performance/`。

## 代码结构

- `Sources/HoverNib/AppDelegate.swift`、`main.swift` — 菜单栏生命周期、语言菜单与按需 `SMAppService.mainApp` 登录项管理。
- `Sources/HoverNib/HotKey.swift` — Carbon 全局组合键注册、冲突保留与长按过滤。
- `Sources/HoverNib/AppLanguage.swift` — 应用内中英文文案与偏好持久化。
- `Sources/HoverNib/AnnotationShortcuts.swift` — 20 项标注快捷键的映射、冲突校验与本地保存。
- `Sources/HoverNib/Session.swift` — 单次标注会话的窗口、工具条、编辑器、事件监听与跨屏撤销栈管理。
- `Sources/HoverNib/Panel.swift`、`Canvas.swift` — 非激活透明浮层、坐标映射与基于 TextKit 的 `InlineEditor`。
- `Sources/HoverNib/Ink.swift` — 矢量笔迹模型、同帧增量提交与抬笔路径合并。
- `Sources/HoverNib/DesignTokens.swift`、`Toolbar.swift`、`InfoPanel.swift` — 原生材质界面组件与可复用提示/设置面板。
- `Scripts/GenerateBrand.swift` — 品牌几何唯一源文件（生成 `Assets/Brand/` 与 `Sources/HoverNib/BrandMark.swift`）。

## 开源协议

本项目基于 [MIT License](LICENSE) 开源。
