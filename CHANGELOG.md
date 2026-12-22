# Changelog

## v0.2.0 — 2026-12-22

**System Tray, Network Diagnostics & Smart App Picker** · 系统托盘、网络测速与智能应用选择器

### Added

- **系统托盘**：右上角关闭自动收起到托盘；左键恢复窗口；右键菜单（打开控制台 / 开启代理 / 全部直连 / 退出控制台）带状态勾选与悬停提示；退出控制台保留代理状态。
- **单实例窗口唤回**：再次启动会恢复最小化 / 隐藏 / 托盘中的已有窗口，处理快速重复启动与窗口移出屏幕；不再只是提示「已在运行」。
- **无控制台启动器**：`MihomoLitePanel.exe`（C# WinExe，`CreateNoWindow` 启动 PowerShell 5.1），源码 `launcher\MihomoLitePanelLauncher.cs` + 编译脚本 `tools\build-launcher.ps1`，使用本项目原创图标 `assets\app.ico`。
- **增强出口测试**：公网 IP、国家/地区/城市、运营商与 ASN（IPWHOIS，备用 ipify）；3 次 HTTPS 延迟取中位数；约 2 MB Cloudflare 下载样本估算 Mbps / MB/s；后台异步、可取消 / 重测、部分失败保留其余结果；界面注明参考性质与约 2 MB 流量消耗。
- **智能应用选择器**：扫描运行中进程、桌面/开始菜单快捷方式、注册表 App Paths、Microsoft Store 应用；自动图标与显示名；搜索、「仅运行中」筛选、刷新、多选批量添加、隐藏已添加项、保留手动输入与浏览文件；后台异步预加载。
- **界面**：同步新版 WPF 布局（窗口缩放 / 自适应 / 滚动列表 / 弹窗卡片），保留开源版设置按钮、首次向导、两套原创封面与自定义封面记忆；新增原创应用图标。

### Changed

- 合并自用版 UI 逻辑到通用化框架：设置/状态/基础配置只读/数据目录/工作副本等通用化改造保持不变。
- 两个后台工作脚本（`src\panel-apps.ps1`、`src\panel-test-exit.ps1`）随源码与 Release 包分发。
- README / README_EN / SECURITY / TESTING 补充托盘、选择器、外部服务与流量说明；测试增至 12 组。

## v0.1.0 — 2026-12-22

首个公开版本 / First public release.

### Added

- Windows PowerShell 5.1 + WPF 图形面板「轻羽代理控制台」：深色冰蓝主题、左侧封面、右侧应用列表、滑动开关。
- 总开关（开启代理 / 全部直连）、出口测试、状态刷新。
- 按应用分流：勾选 = 指向代理组，取消 = `DIRECT`；添加 / 删除进程并校验进程名。
- 只读基础配置；在数据目录生成 `core\config.active.yaml`（注入 `# >>> APP-PROXY-BEGIN >>>` 块，位于 `MATCH` 之前）。
- 通过 mihomo external-controller 热重载与模式校验；事务式失败回滚（文件 / 系统代理 / 核心 / 模式）。
- 可选 Windows 系统代理托管（HKCU `ProxyEnable` / `ProxyServer`，恢复之前的代理地址）。
- 首次配置向导（核心、配置、控制器、Secret、端口、代理组、是否托管系统代理）。
- 内置两张原创渐变星空封面（`tools/generate-art.ps1` 生成）；支持自定义本地 JPG / PNG / BMP 封面并记住选择。
- 单实例保护、原子写入、状态校验、中文与含空格路径支持。
- 自包含测试套件 `tests/run-tests.ps1`（模拟控制器，不触碰真实系统代理）。
- 中英文 README、MIT LICENSE、SECURITY.md、CHANGELOG.md、示例配置 `config/config.example.yaml`。

### Known limitations

- 仅 Windows 10/11 + Windows PowerShell 5.1。
- 不读取系统代理的程序不受进程开关控制（详见 README「按进程分流的适用范围」）。
- 不捆绑 mihomo 核心；不提供节点或订阅。
