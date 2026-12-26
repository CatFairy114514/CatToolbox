<p align="center">
  <img src="Artifacts/Icon.png" alt="Cat的工具箱" width="80">
</p>

<h1 align="center">Cat的工具箱</h1>
<p align="center">在菜单栏切换常用设置，展开独立仪表盘查看整台 Mac 的状态。</p>
<p align="center">
  <a href="https://github.com/CatFairy114514/CatToolbox/releases/tag/v1.12.0"><strong>下载 1.12.0</strong></a>
  · <a href="Docs/安装与回退.md">安装与更新</a>
  · <a href="Docs/使用指南.md">使用指南</a>
  · <a href="Docs/扩展工具.md">开发指南</a>
</p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="Artifacts/Preview/monitor-dark.png">
    <img src="Artifacts/Preview/monitor-light.png" alt="独立监控窗口中的 CPU、GPU、内存、网络、磁盘、进程排行和设备状态" width="100%">
  </picture>
</p>

**macOS 26+** · 原生 SwiftUI 与 AppKit · Apple 芯片预编译包 · 无第三方 Swift 依赖

## 一眼看清系统状态

右键点菜单栏猫头，选「独立监控窗口」，或在工具箱里按 **⌘3**。首次打开会铺满当前桌面的可用区域。可以把监控窗口移到另一块屏幕，关掉主窗口后继续观察。

- **看趋势**　并排查看 CPU、GPU、内存、磁盘读写和上下行流量。刷新间隔可选 1、2 或 5 秒，历史范围可选最近 1、5 或 15 分钟。
- **查波动**　暂停后把指针移到一张曲线上，五张图会同时标出该时刻。打开详情可以单看某个逻辑核心或某块网卡。
- **看进程和设备**　按 CPU、内存或读写排序，核对电池、热状态、主屏和网络出口。共享屏幕前可以隐藏进程名称。

[主窗口](Artifacts/Preview/dashboard-light.png) · [竖屏监控](Artifacts/Preview/monitor-portrait.png) · [暂停对照](Artifacts/Preview/monitor-compare.png) · [核心详情](Artifacts/Preview/dashboard-cores.png)

## 一个菜单，六个工具

<p align="center">
  <img src="Artifacts/Preview/tool-awake-light.png" width="67%" alt="屏幕管理的常亮时长刻度和自动化设置">
  <img src="Artifacts/Preview/liquid-light.png" width="31%" alt="液态玻璃快捷面板中的系统读数和六个工具">
</p>

| 分类 | 工具 | 常用操作 |
| --- | --- | --- |
| 系统与资源 | [情景模式](Docs/使用指南.md#情景模式) | 切换 MC 服务器模式，管理接电防睡眠、空闲熄屏和断电缓冲。服务器进程由用户管理 |
| | [资源预警](Docs/使用指南.md#资源预警) | 监测交换空间、磁盘余量和进程内存增长，查看预警与恢复时间 |
| 显示与远控 | [屏幕管理](Docs/使用指南.md#屏幕管理与常亮计时) | 拖动刻度设定常亮时长、立即熄屏、配置合盖规则和 [UU 虚拟主屏](Docs/使用指南.md#uu-远程自动镜像) |
| | [剪贴板切换](Docs/使用指南.md#剪贴板切换) | 在 UU 远程会话期间暂停选定的 Unic 同步通道，结束后按规则恢复 |
| 网络连接 | [网络诊断](Docs/使用指南.md#网络诊断) | 区分当前出口与首选线路，检查网页访问、切换线路或恢复原顺序 |
| | [校园网](Docs/校园网.md) | 在支持的校园 Wi-Fi 下检查联网状态，按授权使用钥匙串账号进行认证 |

点猫头打开快捷面板。按 **⌘1** 进入主窗口，按 **⌘F** 搜索工具或设置。侧栏可按分类排列，也可自行拖动排序。隐藏快捷卡片会保留后台开关。界面遵循系统的「降低透明度」和「减弱动态效果」设置。

[深色控制中心](Artifacts/Preview/liquid-dark.png) · [网络诊断](Artifacts/Preview/tool-network-dark.png) · [UU 主屏与镜像](Artifacts/Preview/motion-display.png) · [搜索](Artifacts/Preview/search.png) · [外观设置](Artifacts/Preview/settings-dark.png)

截图由预览版使用模拟数据生成。

## 安装与更新

[最新发布](https://github.com/CatFairy114514/CatToolbox/releases/latest) 提供 Apple 芯片应用、源码和 SHA-256 校验表。**预编译应用采用本地签名，未经过 Apple 公证。** macOS 可能阻止首次打开。请先核对来源和校验值。计划自行维护或使用与签名关联的服务时，建议在目标 Mac 上从源码构建。

- 已有安装请沿用原来的签名和安装方式，避免影响钥匙串授权。请在远控、同步暂停、常亮以及 MC 服务器情景结束后更新。详见[安装、验证与回退](Docs/安装与回退.md)。
- UU 远程和 Unic 仅用于对应功能。UU 自动镜像默认开启，内建屏在线时可能显示远程桌面内容。可以在「屏幕管理 → 自动化」关闭。
- 校园网仅支持[指定网络](Docs/校园网.md)。第二站 HTTP 登录默认关闭，启用后可能泄露密码。「设备满时清空在线设备」默认开启，可能使其他设备断网。请仅使用有权访问的账号和网络。

## 从源码试用

需要 Swift 6.2 或更高版本和 macOS 26 或更高版本的 SDK。可用 Xcode 打开 [Package.swift](Package.swift)，也可在终端运行以下命令。

```zsh
git clone --branch v1.12.0 https://github.com/CatFairy114514/CatToolbox.git
cd CatToolbox
swift test --no-parallel
./Scripts/build.sh debug
open "Artifacts/Cat工具箱预览.app"
```

预览版使用独立的应用标识，工具操作使用模拟状态，独立监控读取本机系统指标。无需安装 UU、Unic 或配置校园网账号。完整安装步骤见[本地签名与构建](Docs/安装与回退.md#在自己的-mac-上构建)。

[新增工具](Docs/扩展工具.md) · [界面与动画](Docs/界面组件.md) · [验证方法](Docs/设计与验收.md) · [模块示例](Sources/CatToolbox/Shell/ExampleModule.swift)
