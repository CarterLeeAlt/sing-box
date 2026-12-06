#!/bin/bash

author=CarterLeeAlt

# bash fonts colors
red='\e[31m'
yellow='\e[33m'
gray='\e[90m'
green='\e[92m'
blue='\e[94m'
magenta='\e[95m'
cyan='\e[96m'
none='\e[0m'
_red() { echo -e ${red}$@${none}; }
_blue() { echo -e ${blue}$@${none}; }
_cyan() { echo -e ${cyan}$@${none}; }
_green() { echo -e ${green}$@${none}; }
_yellow() { echo -e ${yellow}$@${none}; }
_magenta() { echo -e ${magenta}$@${none}; }
_red_bg() { echo -e "\e[41m$@${none}"; }

is_err=$(_red_bg 错误!)
is_warn=$(_red_bg 警告!)

err() {
    echo -e "\n$is_err $@\n" && exit 1
}

warn() {
    echo -e "\n$is_warn $@\n"
}

is_core=sing-box
is_core_name=sing-box
is_core_dir=/etc/$is_core
is_core_bin=$is_core_dir/bin/$is_core
is_core_repo=SagerNet/$is_core
is_conf_dir=$is_core_dir/conf
is_log_dir=/var/log/$is_core
is_sh_bin=/usr/local/bin/$is_core
is_sh_dir=$is_core_dir/sh
is_sh_repo=$author/$is_core
is_pkg=(ca-certificates wget curl unzip tar jq qrencode iproute2 procps dnsutils kmod util-linux)
is_config_json=$is_core_dir/config.json
is_tls_cer=$is_core_dir/bin/tls.cer
is_tls_key=$is_core_dir/bin/tls.key

# load bash script.
load() {
    . "$is_sh_dir/src/$1"
}

_run_with_timeout() {
    local seconds=$1
    shift
    if command -v timeout >/dev/null 2>&1; then
        timeout -k 1 "$seconds" "$@"
    else
        "$@"
    fi
}

# wget with progress bar
_wget() {
    local -a progress=()
    if wget --help 2>&1 | grep -- '--show-progress' >/dev/null; then
        progress=(-q --show-progress)
    fi
    _run_with_timeout 180 wget "${progress[@]}" "$@"
}

# print a mesage
msg() {
    case $1 in
    warn)
        local color=$yellow
        ;;
    err)
        local color=$red
        ;;
    ok)
        local color=$green
        ;;
    esac

    echo -e "${color}$(date +'%T')${none}) ${2}"
}

# show help msg
show_help() {
    echo -e "Usage: $0 [-f xxx | -l | -p xxx | -v xxx | -h]"
    echo -e "  -f, --core-file <path>          自定义 $is_core_name 文件路径, e.g., -f /root/$is_core-linux-amd64.tar.gz"
    echo -e "  -l, --local-install             本地获取安装脚本, 使用当前目录"
    echo -e "  -p, --proxy <addr>              使用代理下载, e.g., -p http://127.0.0.1:2333"
    echo -e "  -v, --core-version <ver>        自定义 $is_core_name 版本, e.g., -v v1.8.13"
    echo -e "  -h, --help                      显示此帮助界面\n"
}

# install dependent pkg
install_pkg() {
    local package binary
    local -a missing=() options=(-o Acquire::http::Timeout=10 -o Acquire::https::Timeout=10 -o Acquire::Retries=1)
    for package in "$@"; do
        case $package in
        ca-certificates)
            [[ -s /etc/ssl/certs/ca-certificates.crt ]] || missing+=("$package")
            continue
            ;;
        dnsutils) binary=dig ;;
        iproute2) binary=ss ;;
        procps) binary=sysctl ;;
        kmod) binary=modinfo ;;
        util-linux) binary=flock ;;
        *) binary=$package ;;
        esac
        command -v "$binary" >/dev/null || missing+=("$package")
    done
    if (( ${#missing[@]} )); then
        msg warn "安装依赖包 > ${missing[*]}"
        DEBIAN_FRONTEND=noninteractive _run_with_timeout 120 "$cmd" "${options[@]}" install -y "${missing[@]}" 2>&1 | tee -a "$install_log"
        if (( PIPESTATUS[0] != 0 )); then
            msg warn "更新软件源索引后重试安装..."
            DEBIAN_FRONTEND=noninteractive _run_with_timeout 120 "$cmd" "${options[@]}" update -y 2>&1 | tee -a "$install_log" || :
            DEBIAN_FRONTEND=noninteractive _run_with_timeout 120 "$cmd" "${options[@]}" install -y "${missing[@]}" 2>&1 | tee -a "$install_log"
            if (( PIPESTATUS[0] != 0 )); then
                msg warn "批量安装依赖失败，逐个安装缺失组件..."
                for package in "${missing[@]}"; do
                    DEBIAN_FRONTEND=noninteractive _run_with_timeout 120 "$cmd" "${options[@]}" install -y "$package" 2>&1 | tee -a "$install_log"
                    if (( PIPESTATUS[0] != 0 )); then
                        msg warn "安装 $package 失败。"
                    fi
                done
            fi
        fi
    fi
    if [[ ! -s /etc/ssl/certs/ca-certificates.crt ]]; then
        msg err "缺少 CA 证书文件，请检查 ca-certificates 安装输出。"
        return 1
    fi
    for binary in wget tar curl ss flock; do
        if ! command -v "$binary" >/dev/null; then
            msg err "缺少必需组件 $binary，请检查 $cmd 的安装输出。"
            return 1
        fi
    done
}

# download file with progress
download() {
    local link name output url response
    case $1 in
    core)
        name=$is_core_name
        if [[ ! $is_core_ver ]]; then
            printf '正在检查 %s 最新版本...\n' "$name"
            url="https://api.github.com/repos/${is_core_repo}/releases/latest?v=$RANDOM"
            local api_file=$tmpdir/release.json
            if command -v curl >/dev/null; then
                _run_with_timeout 12 curl -fsSL --connect-timeout 5 --max-time 10 --retry 1 -o "$api_file" "$url" && response=$(<"$api_file") || response=
            else
                _run_with_timeout 12 wget -q --dns-timeout=5 --connect-timeout=5 --read-timeout=5 --tries=2 -O "$api_file" "$url" && response=$(<"$api_file") || response=
            fi
            rm -f -- "$api_file"
            is_core_ver=$(jq -er '.tag_name | select(type == "string" and test("^v[0-9]+(\\.[0-9]+)+$"))' <<<"$response" 2>/dev/null) || {
                msg err "获取 ${name} 最新版本失败."
                return 1
            }
        fi
        link="https://github.com/${is_core_repo}/releases/download/${is_core_ver}/${is_core}-${is_core_ver:1}-linux-${is_arch}.tar.gz"
        output=$core_archive
        ;;
    sh)
        link=https://github.com/${is_sh_repo}/releases/latest/download/code.tar.gz
        name="$is_core_name 脚本"
        output=$script_archive
        ;;
    jq)
        link=https://github.com/jqlang/jq/releases/download/jq-1.7.1/jq-linux-$is_arch
        name="jq"
        output=$jq_file
        ;;
    esac

    msg warn "下载 ${name} > ${link}"
    if _wget -t 3 --dns-timeout=10 --connect-timeout=10 --read-timeout=30 -c "$link" -O "$output.part" &&
        [[ -s $output.part ]] && mv -f -- "$output.part" "$output"; then
        msg ok "${name} 下载完成"
    else
        msg err "${name} 下载失败"
        return 1
    fi
}

check_status() {
    if ! jq --version >/dev/null || [[ ! -s $core_archive || ( ! $local_install && ! -s $script_archive ) ]]; then
        msg err "依赖或安装文件不完整。"
        exit_and_del_tmpdir
    fi
}

# parameters check
pass_args() {
    while [[ $# -gt 0 ]]; do
        case $1 in
        -f | --core-file)
            [[ -z $2 ]] && {
                err "($1) 缺少必需参数, 正确使用示例: [$1 /root/$is_core-linux-amd64.tar.gz]"
            } || [[ ! -f $2 ]] && {
                err "($2) 不是一个常规的文件."
            }
            is_core_file=$2
            shift 2
            ;;
        -l | --local-install)
            [[ ! -f $PWD/src/core.sh || ! -f $PWD/src/public-ip.sh || ! -f $PWD/src/init.sh ||
                ! -f $PWD/src/bbr.sh || ! -f $PWD/install.sh || ! -f $PWD/$is_core.sh ]] && {
                err "当前目录 (${PWD}) 非完整的脚本目录."
            }
            local_install=1
            shift 1
            ;;
        -p | --proxy)
            [[ -z $2 ]] && {
                err "($1) 缺少必需参数, 正确使用示例: [$1 http://127.0.0.1:2333 or -p socks5://127.0.0.1:2333]"
            }
            proxy=$2
            shift 2
            ;;
        -v | --core-version)
            [[ -z $2 ]] && {
                err "($1) 缺少必需参数, 正确使用示例: [$1 v1.8.13]"
            }
            is_core_ver=v${2//v/}
            shift 2
            ;;
        -h | --help)
            show_help
            exit 0
            ;;
        *)
            printf '\n%b (%s) 为未知参数。\n\n' "$is_err" "$1" >&2
            show_help
            exit 1
            ;;
        esac
    done
    [[ $is_core_ver && $is_core_file ]] && {
        err "无法同时自定义 ${is_core_name} 版本和 ${is_core_name} 文件."
    }
    return 0
}

# Preserve only the private installation workspace on failure.
exit_and_del_tmpdir() {
    [[ ! $1 ]] && {
        printf '\n%b 安装失败。日志：%s\n反馈问题：https://github.com/%s/issues\n' \
            "$is_err" "$install_log" "$is_sh_repo" >&2
        exit 1
    }
    rm -rf -- "$tmpdir" || warn "无法清理安装临时目录：$tmpdir"
    exit 0
}

# main
main() {
    pass_args "$@"

    if ! (
        unset ID VERSION_ID
        [[ -r /etc/os-release ]] && . /etc/os-release && [[ $ID == debian && $VERSION_ID == 12 ]]
    ); then
        err "此安装器仅支持 Debian 12 (Bookworm)，请检查 /etc/os-release。"
    fi
    [[ $EUID == 0 ]] || err "请以 root 身份执行安装。"
    cmd=$(type -P apt-get) || err "此系统缺少 apt-get。"
    type -P systemctl >/dev/null || err "此系统缺少 systemctl，请安装 systemd。"

    case $(uname -m):$(dpkg --print-architecture) in
    amd64:amd64 | x86_64:amd64) is_arch=amd64 ;;
    arm64:arm64 | aarch64:arm64) is_arch=arm64 ;;
    *) err "此安装器仅支持 64 位 amd64 或 arm64 系统。" ;;
    esac

    # check old version
    [[ -f $is_sh_bin && -d $is_core_dir/bin && -d $is_sh_dir && -d $is_conf_dir ]] && {
        err "检测到脚本已安装。如需重装，请运行 sb，选择「其他 → 重装脚本」。"
    }

    # show welcome msg
    clear
    echo
    echo "........... $is_core_name script by $author .........."
    echo

    # start installing...
    msg warn "开始安装..."
    [[ $is_core_ver ]] && msg warn "${is_core_name} 版本: ${yellow}$is_core_ver${none}"
    if [[ $proxy ]]; then
        msg warn "使用代理: ${yellow}$proxy${none}"
        export https_proxy=$proxy
    fi

    local tmpdir install_log core_archive script_archive jq_file sh_src_dir core_src_dir staged_core
    tmpdir=$(mktemp -d) || err "无法创建安装临时目录."
    install_log=$tmpdir/install.log
    (umask 077; : >"$install_log") || err "无法创建安装日志：$install_log"
    core_archive=$tmpdir/core.tar.gz
    script_archive=$tmpdir/code.tar.gz
    jq_file=$tmpdir/jq

    # install dependent pkg with progress
    echo -e "\n${yellow}安装依赖包...${none}"
    install_pkg "${is_pkg[@]}" || exit_and_del_tmpdir

    # jq
    if ! jq --version >/dev/null 2>&1; then
        if ! download jq || ! mv -f -- "$jq_file" /usr/bin/jq || ! chmod +x /usr/bin/jq; then
            msg err "无法安装 jq."
            exit_and_del_tmpdir
        fi
        hash -r
        if ! jq --version >/dev/null; then
            msg err "安装后的 jq 无法运行."
            exit_and_del_tmpdir
        fi
    fi

    if [[ $is_core_file ]]; then
        core_archive=$is_core_file
        msg warn "${yellow}${is_core_name} 文件使用 > $is_core_file${none}"
    else
        download core 2>&1 | tee -a "$install_log"
        (( PIPESTATUS[0] == 0 )) || exit_and_del_tmpdir
    fi
    if [[ $local_install ]]; then
        sh_src_dir=$PWD
        msg warn "${yellow}本地获取安装脚本 > $sh_src_dir${none}"
    else
        download sh 2>&1 | tee -a "$install_log"
        (( PIPESTATUS[0] == 0 )) || exit_and_del_tmpdir
        sh_src_dir=$tmpdir/sh
    fi
    check_status

    if [[ ! $local_install ]]; then
        msg warn "解压脚本文件..."
        mkdir -p -- "$sh_src_dir" || exit_and_del_tmpdir
        tar zxf "$script_archive" -C "$sh_src_dir" 2>&1 | tee -a "$install_log"
        (( PIPESTATUS[0] == 0 )) || exit_and_del_tmpdir
    fi
    local required
    for required in install.sh "$is_core.sh" src/bbr.sh src/caddy.sh src/core.sh src/dns.sh \
        src/download.sh src/help.sh src/init.sh src/log.sh src/public-ip.sh src/systemd.sh; do
        if [[ ! -s $sh_src_dir/$required || ! -f $sh_src_dir/$required || -L $sh_src_dir/$required ]] ||
            ! bash -n "$sh_src_dir/$required"; then
            msg err "脚本包不完整或语法无效（$required）。"
            exit_and_del_tmpdir
        fi
    done
    local fn
    for fn in with_conf_lock _remove_legacy_aliases _link_script_commands _ensure_shared_tls add; do
        if ! grep -Eq "^[[:blank:]]*${fn}[[:blank:]]*\([[:blank:]]*\)" "$sh_src_dir/src/core.sh"; then
            msg err "脚本包版本与当前安装器不匹配（src/core.sh 缺少 ${fn}）。"
            exit_and_del_tmpdir
        fi
    done
    if ! grep -Eq '^[[:blank:]]*_bbr_ensure_on_install[[:blank:]]*\([[:blank:]]*\)' "$sh_src_dir/src/bbr.sh" ||
        ! grep -Eq '^[[:blank:]]*install_service[[:blank:]]*\([[:blank:]]*\)' "$sh_src_dir/src/systemd.sh" ||
        ! grep -Eq '^[[:blank:]]*get_ip_dual[[:blank:]]*\([[:blank:]]*\)' "$sh_src_dir/src/public-ip.sh"; then
        msg err "脚本包版本与当前安装器不匹配（缺少必需入口函数）。"
        exit_and_del_tmpdir
    fi
    . "$sh_src_dir/src/public-ip.sh" || exit_and_del_tmpdir

    msg warn "正在获取公网 IP..."
    if ! get_ip_dual; then
        msg err "获取服务器 IP 失败."
        exit_and_del_tmpdir
    fi

    core_src_dir=$tmpdir/core
    mkdir -p -- "$core_src_dir" || exit_and_del_tmpdir
    msg warn "解压 ${is_core_name} 核心文件..."
    tar zxf "$core_archive" --strip-components 1 -C "$core_src_dir" 2>&1 | tee -a "$install_log"
    if (( PIPESTATUS[0] != 0 )) || [[ ! -f $core_src_dir/$is_core ]]; then
        msg err "${is_core_name} 文件无法通过测试."
        exit_and_del_tmpdir
    fi

    timedatectl set-ntp true &>/dev/null || is_ntp_on=1
    mkdir -p -- "$is_sh_dir" "$is_core_dir/bin" "$is_log_dir" "$is_conf_dir" || exit_and_del_tmpdir
    cp -rf -- "$sh_src_dir/install.sh" "$sh_src_dir/$is_core.sh" "$sh_src_dir/src" "$is_sh_dir" 2>&1 | tee -a "$install_log"
    (( PIPESTATUS[0] == 0 )) || exit_and_del_tmpdir
    staged_core=$(mktemp "$is_core_dir/bin/.install.XXXXXX") || exit_and_del_tmpdir
    { cp -f -- "$core_src_dir/$is_core" "$staged_core" && chmod 0755 -- "$staged_core" &&
        mv -fT -- "$staged_core" "$is_core_bin"; } 2>&1 | tee -a "$install_log"
    if (( PIPESTATUS[0] != 0 )); then
        rm -f -- "$staged_core"
        exit_and_del_tmpdir
    fi

    # show a tips msg
    msg ok "生成配置文件..."

    # create systemd service
    load systemd.sh || exit_and_del_tmpdir
    is_new_install=1
    install_service "$is_core" 2>&1 | tee -a "$install_log"
    (( PIPESTATUS[0] == 0 )) || exit_and_del_tmpdir

    load core.sh || exit_and_del_tmpdir
    if load bbr.sh; then
        _bbr_ensure_on_install
    else
        warn "无法加载 BBR 检查脚本，将继续安装。"
    fi
    # create a reality config
    if [[ (-d $is_sh_bin && ! -L $is_sh_bin) || (-d ${is_sh_bin%/*}/sb && ! -L ${is_sh_bin%/*}/sb) ]]; then
        msg err "命令入口路径被目录占用：$is_sh_bin 或 ${is_sh_bin%/*}/sb。"
        exit_and_del_tmpdir
    fi
    { chmod +x -- "$is_sh_dir/$is_core.sh" && _ensure_shared_tls && _remove_legacy_aliases &&
        with_conf_lock add reality && _link_script_commands; } 2>&1 | tee -a "$install_log"
    (( PIPESTATUS[0] == 0 )) || exit_and_del_tmpdir
    # remove tmp dir and exit.
    exit_and_del_tmpdir ok
}

# start.
main "$@"
