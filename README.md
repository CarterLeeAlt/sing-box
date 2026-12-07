# Debian sing-box 安装与管理

本脚本（当前版本 `v1.17`）支持 Debian 11（Bullseye）、Debian 12（Bookworm）、Debian 13（Trixie）的 64 位 `amd64` 和 `arm64` 系统，仅提供 root 交互菜单，依赖 `systemd`。

> 注：Debian 11（Bullseye）LTS 已于 2026 年 8 月 31 日结束，若旧镜像软件源返回 404，请先将 APT 源切换至 `archive.debian.org` 再运行安装器。

## 安装

以 root 身份运行：

```sh
curl -fL https://github.com/CarterLeeAlt/sing-box/raw/main/install.sh | bash
```

如需向安装器传递参数，可通过 `bash -s --` 传入，例如指定核心版本或代理：

```sh
curl -fL https://github.com/CarterLeeAlt/sing-box/raw/main/install.sh | bash -s -- -v v1.12.0
curl -fL https://github.com/CarterLeeAlt/sing-box/raw/main/install.sh | bash -s -- -p http://127.0.0.1:7890
```

### 安装器参数

| 参数 | 说明 |
| --- | --- |
| `-v, --core-version <ver>` | 指定安装的 sing-box 核心版本（不可与 `-f` 同时使用）。 |
| `-f, --core-file <path>` | 使用本地已下载的 sing-box 核心压缩包（不可与 `-v` 同时使用）。 |
| `-p, --proxy <url>` | 为下载步骤设置代理（如 `http://127.0.0.1:7890` 或 `socks5://127.0.0.1:7890`）。 |
| `-l, --local-install` | 从当前目录读取脚本文件，不从 GitHub 下载脚本压缩包。 |
| `-h, --help` | 显示安装器帮助并退出。 |

### 首次安装行为

- 安装器分六步检查依赖、获取安装文件、校验脚本包和网络、部署服务、配置 BBR、初始化默认节点并验证启服。终端逐步显示结果，交互终端中的下载进度原地刷新，依赖安装与部署的详细输出写入私有日志。
- 全程强制校验 HTTPS 证书（自动保障 `ca-certificates`），不跳过证书验证。
- 安装依赖失败且发现系统原有未配置或损坏的 `dpkg` 软件包时，可在终端选择尝试修复、卸载损坏包或跳过。自动卸载会保护关键系统软件包，并检查卸载是否涉及其他包。无交互终端时给出手动处理提示。安装器按实际可用的依赖判定结果，必需依赖就绪后可继续安装。
- 写入前校验脚本包完整性与入口函数，避免版本不匹配导致半成品覆盖。
- 检查 BBR 与 `fq` 队列，尝试清理冲突与重复配置并启用 BBR；环境不支持或应用失败时给出原因并继续安装。
- 初始化共享自签名 TLS 证书与私钥（私钥权限 `0600`，空文件可自愈重建），并生成一个默认 `VLESS-REALITY` 节点。
- 同步执行 `sing-box` 重启并确认服务稳定运行后，才会发布 `/usr/local/bin/sb` 和 `/usr/local/bin/sing-box` 入口软链；若中途失败会保留私有临时目录中的 `install.log` 并打印路径，方便排查后直接重试。

## 日常使用

以 root 身份运行 `sb` 或 `sing-box` 进入交互菜单。入口仅接受无参启动。主菜单按节点管理、服务与维护、工具与帮助分组，展示 sing-box 与已安装 Caddy 的版本和运行状态、当前节点数，以及服务器公网 IPv4、IPv6 和 BBR 状态。菜单及子菜单统一支持回车、`0` 或 `q` 返回/退出。

| 主菜单 | 功能 |
| --- | --- |
| 添加配置 | 先检查 BBR，再从 21 种协议中选一种并生成配置。 |
| 更改配置 | 按当前协议选择可改项目。REALITY 密钥支持自动生成新密钥对或手动输入。 |
| 查看配置 | 显示节点参数以及支持协议的分享链接（唯一备注格式）。 |
| 删除配置 | 支持单选、多个编号、编号区间和 `all` 全选，列出待删清单并要求确认后执行。 |
| 运行管理 | 启动、停止或重启 sing-box。 |
| 更新 | 更新 sing-box 核心、管理脚本或已安装的 Caddy。 |
| 卸载 | 卸载 sing-box，可选同时卸载 Caddy。 |
| 帮助 | 查看交互菜单用法。 |
| 其他 | 启用/修复 BBR、日志管理、测试运行、重装脚本、设置 DNS。 |
| 关于 | 查看项目、核心文档与上游致谢链接。 |

### 添加节点

- `*-TLS`：需提供已解析到本机公网 IPv4（`A`）或 IPv6（`AAAA`）的域名（双栈任一匹配即通过），每个域名仅允许绑定一个受管 TLS 节点。Caddy 负责 TLS，站点配置保存于 `/etc/caddy/sing-box`，节点后端监听回环地址 `127.0.0.1`。首次安装 Caddy 时若 80 或 443 已被占用，会明示两个备用端口并等待确认。
- `Direct`：填写目标地址与目标端口；其余协议选定后自动生成配置。
- 随机监听端口统一从 `20000–32767` 抽取，自动避开当前监听及已保存配置的端口；凭据与 TLS 路径按协议随机生成。
- 21 种协议包括：TUIC、Trojan、Hysteria2、Shadowsocks、Socks、Direct、VMess（WS / TCP / HTTP / QUIC）、VLESS（REALITY / HTTP2-REALITY），以及 VMess、VLESS、Trojan 各自的 WS / H2 / HTTPUpgrade TLS 变体。

### BBR、日志与 DNS

- **BBR**：检查 `/etc/sysctl.d/*.conf`（及存在的 `/etc/sysctl.conf`），展示冲突、重复和后加载覆盖项，并对 `/run/sysctl.d`、`/usr/local/lib/sysctl.d`、`/usr/lib/sysctl.d` 等系统目录中晚于 `99-bbr.conf` 的冲突配置发出只读告警（不修改系统目录文件）；添加节点时可当场修复或在提示后继续。持久化配置写入 `/etc/sysctl.d/99-bbr.conf`，卸载或重装后仍保留供系统使用。
- **日志管理**：在「其他 → 日志管理」中实时查看日志、设置日志级别、禁用日志或清空日志文件；修改 `config.json` 前经 `sing-box check` 校验。
- **设置 DNS**：在「其他 → 设置 DNS」中内置 `1.1.1.1`、`8.8.8.8`、`h3://dns.google/dns-query`、`h3://cloudflare-dns.com/dns-query`、`h3://family.cloudflare-dns.com/dns-query`、`set`（自定义）与 `none`（清空）。自定义支持 IPv4、IPv6 及 `tcp`/`udp`/`tls`/`https`/`quic`/`h3` URL（支持端口、带方括号 IPv6 以及 `https`/`h3` 路径），写入前通过 `sing-box check` 校验，校验失败时保留原配置。

### 更新、重装与卸载

- **更新**：更新运行中的 sing-box 核心或 Caddy 时在目标文件系统暂存并以 `mv -fT` 原子替换；更新脚本时先解包校验全部必需脚本语法再整目录替换，并在失败或收到中断信号时自动回滚旧版目录。
- **重装脚本**：在「其他 → 重装脚本」经 `[y/N]` 确认后，彻底清理旧配置、节点、核心、脚本、日志、服务单元与旧命令别名再全新安装；保留系统 `/etc/sysctl.d/99-bbr.conf`。若选择保留 Caddy 服务，仍会删除本脚本管理的 Caddy 站点。
- **卸载**：停止并禁用服务、删除服务单元并执行 `systemctl daemon-reload`，精确清理 `/root/.bashrc` 中旧版写入的 `sb`/`sing-box` 别名（不误删其他自定义配置），保留 `/etc/sysctl.d/99-bbr.conf`。

## 常用文件与目录

| 路径 | 用途 |
| --- | --- |
| `/etc/sing-box/config.json` | sing-box 主配置（日志、DNS 等全局项） |
| `/etc/sing-box/conf/` | 各节点独立 JSON 配置文件 |
| `/etc/sing-box/bin/` | `sing-box` 核心及共享自签名证书 `tls.cer`、`tls.key`（`0600`） |
| `/etc/sing-box/sh/` | 管理脚本目录（`install.sh`、`sing-box.sh`、`src/`） |
| `/var/log/sing-box/` | 运行日志目录（`access.log`、`error.log`） |
| `/etc/caddy/sing-box/` | 本脚本管理的 Caddy TLS 站点配置目录 |
| `/etc/sysctl.d/99-bbr.conf` | 持久化 BBR 内核参数（卸载与重装均保留） |
| `/usr/local/bin/sb`、`/usr/local/bin/sing-box` | 交互菜单入口软链 |

## 旧版升级说明（`v1.14` 及以前 → `v1.17`）

- `v1.15` 起改为纯交互菜单，移除了命令行子命令模式（仅支持无参启动 `sb` / `sing-box`）；当前支持 Debian 11 / 12 / 13。
- Caddy 站点配置目录由 `/etc/caddy/233boy` 调整为 `/etc/caddy/sing-box`（不再保留旧目录迁移垫片），且安装器不再向 `/root/.bashrc` 写入别名。
- 如从 `v1.14` 或更早版本升级，建议先备份节点参数，再在菜单执行重装或卸载旧版后全新安装。

## 项目链接

[项目仓库](https://github.com/CarterLeeAlt/sing-box) · [反馈问题](https://github.com/CarterLeeAlt/sing-box/issues) · [sing-box 核心文档](https://sing-box.sagernet.org/)

基于 [233boy/sing-box](https://github.com/233boy/sing-box) 改造，遵循 GPL-3.0 协议。
