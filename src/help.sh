#!/bin/bash

show_help() {
    printf '\n%s 管理脚本 %s\n\n' "$is_core_name" "$is_sh_ver"
    printf '%s\n' \
        '支持 Debian 11/12/13（Bullseye/Bookworm/Trixie），64 位 amd64 或 arm64。' \
        '以 root 身份运行 sb 或 sing-box 进入菜单。主菜单回车、0 或 q 退出。' \
        '' \
        '添加配置  检查 BBR 后从 21 种协议中选用，包括 Direct。' \
        "          随机监听端口 ${is_random_port_min}–${is_random_port_max}，避开监听和已保存的端口。" \
        '          *-TLS 协议每个域名限一个节点，Caddy 站点位于 /etc/caddy/sing-box。' \
        '          Direct 填写目标地址和端口，其余协议直接生成。' \
        '更改配置  选配置，再按协议选择可修改的参数。' \
        '          REALITY 更改密钥可自动生成新密钥对或手动输入。' \
        '查看配置  显示节点参数以及支持协议的分享链接。' \
        '删除配置  支持单选、多选、区间或 all，列出待删除文件后确认。' \
        '运行管理  启动、停止或重启 sing-box。' \
        '更新      更新核心、脚本或已安装的 Caddy。' \
        '卸载      卸载 sing-box，可选同时卸载 Caddy。' \
        '帮助      显示本页。' \
        '其他      启用/修复 BBR、日志管理、测试运行、重装脚本、设置 DNS。' \
        '          重装经确认后彻底清除旧配置、节点、核心、脚本与日志，保留系统 BBR。' \
        '关于      查看项目和上游链接。' \
        '' \
        '首次安装会尝试自动启用或修复 BBR。主菜单显示其当前状态和简要原因。' \
        '日志管理支持实时查看、设置级别、禁用和清空。回车、0 或 q 返回。' \
        ''
}

about() {
    msg "\n项目：https://github.com/${is_sh_repo}"
    msg "$is_core_name 核心：https://github.com/${is_core_repo}"
    msg "$is_core_name 文档：https://sing-box.sagernet.org/"
    msg '基于 233boy/sing-box 改造，遵循 GPL-3.0 协议。https://github.com/233boy/sing-box\n'
}
