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

# root
[[ $EUID != 0 ]] && err "当前非 ${yellow}ROOT用户.${none}"

# yum or apt-get, ubuntu/debian/centos
cmd=$(type -P apt-get || type -P yum)
[[ ! $cmd ]] && err "此脚本仅支持 ${yellow}(Ubuntu or Debian or CentOS)${none}."

# systemd
[[ ! $(type -P systemctl) ]] && {
    err "此系统缺少 ${yellow}(systemctl)${none}, 请尝试执行:${yellow} ${cmd} update -y;${cmd} install systemd -y ${none}来修复此错误."
}

# x64
case $(uname -m) in
amd64 | x86_64)
    is_arch=amd64
    ;;
*aarch64* | *armv8*)
    is_arch=arm64
    ;;
*)
    err "此脚本仅支持 64 位系统..."
    ;;
esac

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
is_dns_pkg=dnsutils
[[ ${cmd##*/} == yum ]] && is_dns_pkg=bind-utils
is_pkg=(wget tar curl jq "$is_dns_pkg")
is_config_json=$is_core_dir/config.json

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

# wget add --no-check-certificate with progress bar
_wget() {
    local -a progress=()
    if wget --help 2>&1 | grep -- '--show-progress' >/dev/null; then
        progress=(-q --show-progress)
    fi
    _run_with_timeout 180 wget --no-check-certificate "${progress[@]}" "$@"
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

    exit 0
}

# install dependent pkg
install_pkg() {
    local package binary
    local -a missing=() options
    case ${cmd##*/} in
    apt-get) options=(-o Acquire::http::Timeout=10 -o Acquire::https::Timeout=10 -o Acquire::Retries=1) ;;
    yum) options=(--setopt=timeout=10 --setopt=retries=2) ;;
    esac
    for package in "$@"; do
        binary=$package
        [[ $package == "$is_dns_pkg" ]] && binary=dig
        command -v "$binary" >/dev/null || missing+=("$package")
    done
    if (( ${#missing[@]} )); then
        msg warn "安装依赖包 > ${missing[*]}"
        if [[ ${cmd##*/} == apt-get ]]; then
            DEBIAN_FRONTEND=noninteractive _run_with_timeout 120 "$cmd" "${options[@]}" install -y "${missing[@]}" 2>&1 | tee -a "$install_log"
        else
            _run_with_timeout 120 "$cmd" "${options[@]}" install -y "${missing[@]}" 2>&1 | tee -a "$install_log"
        fi
        if (( PIPESTATUS[0] != 0 )); then
            if [[ ${cmd##*/} == apt-get ]]; then
                msg warn "更新软件源索引后重试安装..."
                DEBIAN_FRONTEND=noninteractive _run_with_timeout 120 "$cmd" "${options[@]}" update -y 2>&1 | tee -a "$install_log" || :
                DEBIAN_FRONTEND=noninteractive _run_with_timeout 120 "$cmd" "${options[@]}" install -y "${missing[@]}" 2>&1 | tee -a "$install_log"
            else
                msg warn "尝试补充软件源后重试安装..."
                _run_with_timeout 120 "$cmd" "${options[@]}" install -y epel-release 2>&1 | tee -a "$install_log" || :
                _run_with_timeout 120 "$cmd" "${options[@]}" install -y "${missing[@]}" 2>&1 | tee -a "$install_log"
            fi
            if (( PIPESTATUS[0] != 0 )); then
                msg warn "批量安装依赖失败，逐个安装缺失组件..."
                for package in "${missing[@]}"; do
                    binary=$package
                    [[ $package == "$is_dns_pkg" ]] && binary=dig
                    command -v "$binary" >/dev/null && continue
                    if [[ ${cmd##*/} == apt-get ]]; then
                        DEBIAN_FRONTEND=noninteractive _run_with_timeout 120 "$cmd" "${options[@]}" install -y "$package" 2>&1 | tee -a "$install_log"
                    else
                        _run_with_timeout 120 "$cmd" "${options[@]}" install -y "$package" 2>&1 | tee -a "$install_log"
                    fi
                    if (( PIPESTATUS[0] != 0 )); then
                        msg warn "安装 $package 失败。"
                    fi
                done
            fi
        fi
    fi
    for binary in wget tar curl; do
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
                _run_with_timeout 12 wget --no-check-certificate -q --dns-timeout=5 --connect-timeout=5 --read-timeout=5 --tries=2 -O "$api_file" "$url" && response=$(<"$api_file") || response=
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
            [[ ! -f $PWD/src/core.sh || ! -f $PWD/src/public-ip.sh || ! -f $PWD/$is_core.sh ]] && {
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
            ;;
        *)
            echo -e "\n${is_err} ($@) 为未知参数...\n"
            show_help
            ;;
        esac
    done
    [[ $is_core_ver && $is_core_file ]] && {
        err "无法同时自定义 ${is_core_name} 版本和 ${is_core_name} 文件."
    }
}

# exit and remove tmpdir
exit_and_del_tmpdir() {
    rm -rf -- "$tmpdir"
    [[ ! $1 ]] && {
        msg err "哦豁.."
        msg err "安装过程出现错误..."
        echo -e "反馈问题) https://github.com/${is_sh_repo}/issues"
        echo
        exit 1
    }
    exit 0
}

# remove sb alias and symlink
remove_sb_alias() {
    # Remove alias from .bashrc
    sed -i '/alias sb=/d' /root/.bashrc 2>/dev/null
    # Remove symlink
    rm -f "${is_sh_bin%/*}/sb" 2>/dev/null
}

# main
main() {

    # check old version
    [[ -f $is_sh_bin && -d $is_core_dir/bin && -d $is_sh_dir && -d $is_conf_dir ]] && {
        err "检测到脚本已安装, 如需重装请使用${green} ${is_core} reinstall ${none}命令."
    }

    # check parameters
    [[ $# -gt 0 ]] && pass_args "$@"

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

    local tmpdir install_log=/tmp/sb_install.log core_archive script_archive jq_file sh_src_dir core_src_dir
    tmpdir=$(mktemp -d) || err "无法创建安装临时目录."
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
        download core || exit_and_del_tmpdir
    fi
    if [[ $local_install ]]; then
        sh_src_dir=$PWD
        msg warn "${yellow}本地获取安装脚本 > $sh_src_dir${none}"
    else
        download sh || exit_and_del_tmpdir
        sh_src_dir=$tmpdir/sh
    fi
    check_status

    if [[ ! $local_install ]]; then
        msg warn "解压脚本文件..."
        mkdir -p -- "$sh_src_dir" || exit_and_del_tmpdir
        tar zxf "$script_archive" -C "$sh_src_dir" 2>&1 | tee -a "$install_log"
        (( PIPESTATUS[0] == 0 )) || exit_and_del_tmpdir
    fi
    if [[ ! -f $sh_src_dir/src/public-ip.sh || ! -f $sh_src_dir/src/core.sh || ! -f $sh_src_dir/$is_core.sh ]]; then
        msg err "脚本包不完整。"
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
    mkdir -p -- "$is_sh_dir" "$is_core_dir/bin" || exit_and_del_tmpdir
    cp -rf -- "$sh_src_dir"/* "$is_sh_dir" 2>&1 | tee -a "$install_log"
    (( PIPESTATUS[0] == 0 )) || exit_and_del_tmpdir
    cp -rf -- "$core_src_dir"/* "$is_core_dir/bin" 2>&1 | tee -a "$install_log"
    (( PIPESTATUS[0] == 0 )) || exit_and_del_tmpdir

    # add alias
    remove_sb_alias
    echo "alias sb=$is_sh_bin" >>/root/.bashrc
    echo "alias $is_core=$is_sh_bin" >>/root/.bashrc

    # core command
    ln -sf "$is_sh_dir/$is_core.sh" "$is_sh_bin" || exit_and_del_tmpdir
    ln -sf "$is_sh_dir/$is_core.sh" "${is_sh_bin%/*}/sb" || exit_and_del_tmpdir

    # chmod
    chmod +x "$is_core_bin" "$is_sh_bin" "${is_sh_bin%/*}/sb" || exit_and_del_tmpdir

    # create log dir
    mkdir -p $is_log_dir

    # show a tips msg
    msg ok "生成配置文件..."

    # create systemd service
    load systemd.sh || exit_and_del_tmpdir
    is_new_install=1
    install_service "$is_core" 2>&1 | tee -a "$install_log"
    (( PIPESTATUS[0] == 0 )) || exit_and_del_tmpdir

    # create condf dir
    mkdir -p $is_conf_dir

    load core.sh || exit_and_del_tmpdir
    # create a reality config
    add reality || exit_and_del_tmpdir
    # remove tmp dir and exit.
    exit_and_del_tmpdir ok
}

# start.
main "$@"
