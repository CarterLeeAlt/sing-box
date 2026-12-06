# Debian 12 sing-box 安装与管理

本脚本专用于 Debian 12（Bookworm）的 64 位 `amd64` 和 `arm64` 系统。安装需要 root 权限和 systemd。

## 安装

以 root 身份运行：

```sh
curl -fL https://github.com/CarterLeeAlt/sing-box/raw/main/install.sh | bash
```

首次安装会检查 BBR 与 `fq` 队列，尝试清理冲突和重复设置并启用 BBR，然后创建一个 VLESS-REALITY 节点。环境不支持 BBR 或应用失败时，安装器会给出原因并继续安装。sing-box 服务通过启动检查后才会创建菜单入口，安装失败时会显示诊断日志路径。

安装器还支持 `-l` 从当前目录取脚本、`-v` 指定 sing-box 版本、`-p` 指定下载代理、`-f` 指定本地核心压缩包和 `-h` 查看安装器帮助。

## 日常使用

以 root 身份运行 `sb` 或 `sing-box` 进入交互菜单。入口仅接受无参启动。主菜单显示 sing-box 和已安装的 Caddy 的版本及运行状态，以及公网 IPv4、IPv6 和 BBR 状态。回车、`0` 或 `q` 退出主菜单。

| 主菜单 | 功能 |
| --- | --- |
| 添加配置 | 先检查 BBR，再从 21 种协议中选一种并生成配置。 |
| 更改配置 | 按当前协议选择可改项目。REALITY 密钥可自动生成新密钥对或手动输入。 |
| 查看配置 | 显示参数。支持分享链接的协议还会显示链接和本地终端二维码。 |
| 删除配置 | 支持单选、多个编号、编号区间和 `all` 全选，执行前列出文件并要求确认。 |
| 运行管理 | 启动、停止或重启 sing-box。 |
| 更新 | 更新核心、脚本或已安装的 Caddy。 |
| 卸载 | 移除 sing-box，可选同时卸载 Caddy。 |
| 帮助 | 查看交互菜单用法。 |
| 其他 | 启用或修复 BBR、管理日志、测试运行、重装脚本和设置 DNS。 |
| 关于 | 查看项目和上游链接。 |

「其他 → 重装脚本」会在确认后彻底清理旧配置、节点、核心、脚本、日志、服务单元和旧命令别名，再全新安装。系统 BBR 设置保留。保留 Caddy 服务时，仍会删除 sing-box 管理的站点。

### 添加节点

- `*-TLS` 使用解析到服务器公网 IPv4 或 IPv6 的域名，每个域名仅可用于一个节点。Caddy 负责 TLS，站点配置保存在 `/etc/caddy/sing-box`，节点后端使用回环监听。首次安装 Caddy 时，如果 80 或 443 已被占用，菜单会明示两个备用端口并要求确认。
- `Direct` 填写目标地址和目标端口。其他协议选定后直接生成配置。
- 随机监听端口统一从 `20000–32767` 抽取，避开正在监听和已写入配置的端口。菜单会按协议生成独立凭据和 TLS 路径。
- 21 种协议包括 TUIC、Trojan、Hysteria2、Shadowsocks、Socks、Direct、VMess 的 WS/TCP/HTTP/QUIC、VLESS 的 REALITY/HTTP2-REALITY，以及 VMess、VLESS、Trojan 各自的 WS/H2/HTTPUpgrade TLS 变体。

### BBR 与日志

- BBR 检查 `/etc/sysctl.conf` 和 `/etc/sysctl.d/*.conf`，展示冲突、重复及后加载的设置。创建节点时可选择当场修复或在提示后继续。持久化设置保存在 `/etc/sysctl.d/99-bbr.conf`，卸载后仍供系统使用。
- 在「其他 → 日志管理」可实时查看、设置日志级别、禁用日志或清空日志文件。日志菜单可用回车、`0` 或 `q` 返回。

## 项目链接

[反馈问题](https://github.com/CarterLeeAlt/sing-box/issues) · [sing-box 核心文档](https://sing-box.sagernet.org/)

基于 [233boy/sing-box](https://github.com/233boy/sing-box) 改造，遵循 GPL-3.0 协议。
