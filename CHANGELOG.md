# Changelog

## v0.1.0 — 2026-12-22

首个公开版本 / First public release.

### Added

- Windows PowerShell 5.1 + WPF 图形面板「轻羽代理控制台」：深色冰蓝主题、左侧封面、右侧应用列表、滑动开关。
- 总开关（开启代理 / 全部直连）、出口测试、状态刷新。
- 按应用分流：勾选 = 指向代理组，取消 = `DIRECT`；添加 / 删除进程并校验进程名。
- 只读基础配置；在数据目录生成 `core\config.active.yaml`（注入 `# >>> APP-PROXY-BEGIN >>>` 块，位于 `MATCH` 之前）。
- 通过 mihomo external-controller 热重载与模式校验；事务式失败回滚（文件 / 系统代理 / 核心 / 模式）。
- 可选 Windows 系统代理托管（HKCU `ProxyEnable` / `ProxyServer`，恢复之前的代理地址）。
- 首次配置向导弹窗（核心、配置、控制器、Secret、端口、代理组、是否托管系统代理）。
- 内置两张原创渐变星空封面（`tools/generate-art.ps1` 生成）；支持自定义本地 JPG / PNG / BMP 封面并记住选择。
- 单实例保护（命名 Mutex）、原子写入、状态校验、中文与含空格路径支持。
- 自包含测试套件 `tests/run-tests.ps1`（模拟控制器，不触碰真实系统代理）。
- 中英文 README、MIT LICENSE、SECURITY.md、CHANGELOG.md、示例配置 `config/config.example.yaml`。

### Known limitations

- 仅 Windows 10/11 + Windows PowerShell 5.1。
- 不读取系统代理的程序不受进程开关控制（详见 README「按进程分流的适用范围」）。
- 不捆绑 mihomo 核心；不提供节点或订阅。
