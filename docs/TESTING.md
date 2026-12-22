# 测试说明 / Testing

## 如何运行

```powershell
powershell -NoProfile -STA -ExecutionPolicy Bypass -File tests\run-tests.ps1
```

- 环境：Windows PowerShell 5.1（测试会在 `%TEMP%` 下创建含中文和空格的独立临时目录，结束时清理）。
- 控制器：`tests/mock-controller.ps1` 在 `localhost:<随机端口>` 上模拟 mihomo external-controller（`/version`、`/configs` GET/PATCH/PUT、`/proxies/<name>`，支持 401/500 故障注入）。
- 测试设置 `manageSystemProxy=false`，**不会写入或改动真实的 Windows 系统代理**，也不会启动真实 mihomo 核心或触碰任何真实代理配置。
- 全部测试通过时退出码为 0；有失败时为 1。

## 覆盖的 12 组用例（最近一次运行：12/12 通过）

| # | 用例 | 验证点 |
|---|---|---|
| 1 | PowerShell 5.1 语法 / UTF-8 BOM / XAML 解析 | 所有 `.ps1` 通过解析器且带 BOM；新版 `panel.xaml`、`wizard.xaml` 可解析 |
| 2 | 首次启动未配置 | `-DumpStatus` 退出码 3 输出「尚未配置」；`-ApplyOnly` 报「尚未完成首次配置」 |
| 3 | 中文 + 空格路径 / 热重载 / 规则块 | 生成 `core\config.active.yaml`，含 `PROCESS-NAME,...` 规则块且在 `MATCH` 之前；基础配置哈希不变；mock 记录到热重载与 `rule` 模式 |
| 4 | 控制器认证失败 | 错误 Secret → 报「控制器认证失败（HTTP 401）」，不生成工作配置、状态文件不变 |
| 5 | 热重载 HTTP 500 → 回滚 | 模拟待应用的更改 + mock `PUT /configs` 返回 500 → 工作配置与状态文件恢复、核心模式不变 |
| 6 | 总开关 off/on + 模式 PATCH 失败回滚 | `master=false` → mock 记录 `direct`；PATCH 500 → 文件/模式回滚；再开启恢复 `rule` |
| 7 | 核心离线 / 启动失败 / 控制器离线 | 核心路径不存在 → 「找不到 mihomo 核心程序」；PID 存在但控制器离线 → 明确报错 |
| 8 | 配置损坏 / 缺 rules / 重复标记 | 损坏的 `state.json` 报错且原文件不被覆盖；无 `rules:` 报错；基础配置含 APP-PROXY 标记被拒绝 |
| 9 | 自定义封面偏好保存与恢复 | 自定义路径（中文 + 空格）经 `Write-Theme`/`Read-Theme` 往返一致；预设切换；不存在文件/非法预设被拒绝 |
| 10 | 单实例 Mutex | 已持有面板锁时 `-ApplyOnly` 被拒绝并提示「正在使用配置」（GUI 重复启动的窗口唤回为 Win32 行为，未在无头测试中自动执行） |
| 11 | 示例配置与原创素材 | 示例配置不含 APP-PROXY 标记、含占位地址与 `find-process-mode: strict`；两张封面存在 |
| 12 | UI 绑定、启动器与工作脚本 | 主脚本引用的 `$ui.*` 控件在 `panel.xaml` 中都有对应 `x:Name`；`panel-apps.ps1` / `panel-test-exit.ps1` 存在且含关键扫描 / 测速逻辑；`MihomoLitePanel.exe` 存在且为 Windows GUI 子系统（无控制台）；启动器源码与 `assets\app.ico` 存在 |

## 未自动覆盖的部分（如实说明）

- 未在测试中启动真实的 mihomo 核心（核心启动走 Start-Process，被测的是离线 / 失败路径；真实核心的热重载已通过 mock 协议路径验证）。
- 系统代理注册表写入因破坏性原因不在自动测试中执行（设置 `manageSystemProxy=false`）。
- 系统托盘（NotifyIcon 菜单）、重复启动唤回已有窗口、应用选择器实时扫描、出口测速的实际网络请求均为人工在脱敏演示环境验证；`docs/screenshots/panel.png` 为该演示环境（mock 控制器 + 示例数据）的截图。
- 该测试在 Windows PowerShell 5.1 下执行；Windows 11 + .NET Framework 4.8 环境。
