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

_step() {
    printf '\n\e[1m%b[%d/%d] %s%b\n' "$cyan" "$1" "$2" "$3" "$none"
    _log_write "[$1/$2] $3"
}

_info() {
    printf '  %s\n' "$*"
    _log_write "$*"
}

_ok() {
    printf '  %b✓ %s%b\n' "$green" "$*" "$none"
    _log_write "完成：$*"
}

_warn() {
    printf '  %b! %s%b\n' "$yellow" "$*" "$none"
    _log_write "警告：$*"
}

_fail() {
    printf '  %b✗ %s%b\n' "$red" "$*" "$none" >&2
    _log_write "错误：$*"
}

_log_write() {
    [[ ! ${install_log-} ]] || printf '[%(%T)T] %s\n' -1 "$*" >>"$install_log"
}

_run_logged() {
    local description=$1 status
    shift
    _log_write "--- $description ---"
    if "$@" >>"$install_log" 2>&1; then
        return 0
    else
        status=$?
        _log_write "$description：退出码 $status"
        return "$status"
    fi
}

err() {
    _fail "$*"
    exit 1
}

warn() {
    _warn "$*"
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
is_pkg=(ca-certificates wget curl tar jq iproute2 procps bind9-dnsutils kmod util-linux)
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
    if [[ -t 2 ]] && [[ $(wget --help 2>&1) == *--show-progress* ]]; then
        _run_with_timeout 180 wget -q --show-progress --progress=bar:force:noscroll "$@"
    else
        _run_with_timeout 180 wget -q "$@" >>"$install_log" 2>&1
    fi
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

_missing_pkgs() {
    local package binary
    for package in "$@"; do
        case $package in
        ca-certificates)
            [[ -s /etc/ssl/certs/ca-certificates.crt ]] || printf '%s\n' "$package"
            continue
            ;;
        jq)
            command -v jq >/dev/null && jq --version >/dev/null 2>&1 || printf '%s\n' "$package"
            continue
            ;;
        bind9-dnsutils) binary=dig ;;
        iproute2) binary=ss ;;
        procps) binary=sysctl ;;
        kmod) binary=modinfo ;;
        util-linux) binary=flock ;;
        *) binary=$package ;;
        esac
        command -v "$binary" >/dev/null || printf '%s\n' "$package"
    done
    return 0
}

_list_broken_dpkg_pkgs() {
    local packages broken rc
    packages=$(dpkg-query -W -f='${binary:Package}\t${Status}\n' 2>>"${install_log:-/dev/null}") || {
        rc=$?
        _log_write "查询 dpkg 状态失败：退出码 $rc"
        return 1
    }
    broken=$(
        set -o pipefail
        {
            awk -F '\t' '$2 ~ / (half-configured|half-installed|unpacked|triggers-awaited|triggers-pending)$|^[^ ]+ reinstreq / {print $1}' \
                <<<"$packages" | LC_ALL=C sort -u
        } 2>>"${install_log:-/dev/null}"
    ) || {
        rc=$?
        _log_write "解析 dpkg 状态失败：退出码 $rc"
        return 1
    }
    [[ ! $broken ]] || printf '%s\n' "$broken"
}

_is_protected_pkg() {
    local package=$1 metadata line
    case ${package%%:*} in
    openssh-server | openssh-client | dpkg | apt | systemd | systemd-sysv | libc6 | bash | coreutils | linux-image-*)
        return 0
        ;;
    esac
    # If the metadata cannot be read, do not risk purging the package.
    metadata=$(dpkg-query -W -f='${Essential}\t${Protected}\t${Priority}\n' -- "$package" 2>>"${install_log:-/dev/null}") || return 0
    while IFS= read -r line; do
        case $line in
        yes$'\t'* | *$'\t'yes$'\t'* | *$'\t'required) return 0 ;;
        esac
    done <<<"$metadata"
    return 1
}

_pkg_logged() {
    local description=$1
    shift
    if ! DEBIAN_FRONTEND=noninteractive _run_logged "$description" _run_with_timeout 120 "$@" </dev/null; then
        _warn "$description 未成功。"
        return 1
    fi
}

_purge_broken_pkgs() {
    local package plan remaining action planned_pkg key pkg_status purge_ok=1 cfg_ok=1
    local -a purgeable=() still_installed=()
    local -A allowed=()
    for package in "$@"; do
        if _is_protected_pkg "$package"; then
            _warn "拒绝自动卸载受保护或无法核验的软件包 $package，请手动排查。"
        else
            purgeable+=("$package")
            key=${package%:${is_arch:-}}
            allowed[$key]=1
        fi
    done
    (( ${#purgeable[@]} )) || return 1

    _log_write "--- 检查卸载计划：${purgeable[*]} ---"
    if ! plan=$(LC_ALL=C _run_with_timeout 120 "$cmd" -s purge -- "${purgeable[@]}" 2>>"$install_log"); then
        _log_write "$plan"
        _warn '无法确认卸载计划，请手动排查。'
        return 1
    fi
    _log_write "$plan"
    while read -r action planned_pkg _; do
        [[ $action == Remv || $action == Purg ]] || continue
        key=${planned_pkg%:${is_arch:-}}
        if [[ ! ${allowed[$key]+yes} ]] || _is_protected_pkg "$planned_pkg"; then
            _warn "此操作还会卸载 $planned_pkg，已取消自动卸载，请手动排查。"
            return 1
        fi
    done <<<"$plan"
    _pkg_logged "卸载损坏软件包：${purgeable[*]}" "$cmd" purge -y -- "${purgeable[@]}" || purge_ok=0
    _pkg_logged '重新配置系统软件包' dpkg --configure -a || cfg_ok=0
    for package in "${purgeable[@]}"; do
        if pkg_status=$(dpkg-query -W -f='${Status}\n' -- "$package" 2>/dev/null) && [[ $pkg_status == *' installed' ]]; then
            still_installed+=("$package")
        fi
    done
    if ! remaining=$(_list_broken_dpkg_pkgs); then
        _warn '无法复核 dpkg 软件包状态，请手动排查。'
    elif [[ $remaining ]]; then
        _warn "卸载后仍存在损坏包：${remaining//$'\n'/ }。"
    elif (( ${#still_installed[@]} )); then
        _warn "目标软件包未被卸载（当前仍处于已安装状态）：${still_installed[*]}。"
    elif (( !purge_ok || !cfg_ok )); then
        _warn 'dpkg 已无异常包，但卸载或配置命令返回非 0，请核对系统包状态。'
    else
        _ok '损坏软件包已清理，dpkg 状态复核通过。'
        return 0
    fi
    return 1
}

_handle_broken_dpkg_pkgs() (
    local kind=$1 label choice tty_fd remaining repair_ok package
    shift
    local -a broken=("$@")
    local -a unresolved=()
    local -A remaining_map=()
    (( ${#broken[@]} )) || return 0
    if [[ $kind == existing ]]; then
        label='系统原有未配置/损坏的软件包'
    else
        label='本轮仍待配置的软件包'
    fi
    _log_write "检测到$label：${broken[*]}"
    if ! [[ -r /dev/tty && -w /dev/tty ]] || ! { exec {tty_fd}<>/dev/tty; } 2>/dev/null; then
        _warn "检测到$label：${broken[*]}（无交互终端）。"
        _warn '可手动修复：先运行 dpkg --configure -a，再运行 apt-get install -f -y --no-remove。'
        if [[ $kind == existing ]]; then
            _warn '如需卸载，请先核对包名和依赖，再运行 apt-get purge -y <包名>。'
        fi
        return 1
    fi

    printf '  ! 检测到%s：%s\n' "$label" "${broken[*]}" >&"$tty_fd"
    printf '%s\n' '    1) 尝试修复（先运行 dpkg --configure -a，再运行 apt-get install -f -y --no-remove）' >&"$tty_fd"
    if [[ $kind == existing ]]; then
        printf '    2) 卸载损坏包（apt-get purge -y %s，受保护的软件包除外）\n' "${broken[*]}" >&"$tty_fd"
    fi
    printf '%s\n' '    3) 暂不处理，继续安装 [默认]' >&"$tty_fd"
    while :; do
        printf '    请选择：' >&"$tty_fd"
        IFS= read -r choice <&"$tty_fd" || choice=
        case $choice in
        1)
            _pkg_logged '重新配置系统软件包' dpkg --configure -a || :
            repair_ok=1
            _pkg_logged '修复软件包依赖' "$cmd" "${options[@]}" install -f -y --no-remove || repair_ok=0
            if ! remaining=$(_list_broken_dpkg_pkgs); then
                _warn '无法复核 dpkg 软件包状态，请手动排查。'
                return 1
            fi
            while IFS= read -r package; do
                [[ ! $package ]] || remaining_map[$package]=1
            done <<<"$remaining"
            for package in "${broken[@]}"; do
                [[ ! ${remaining_map[$package]+yes} ]] || unresolved+=("$package")
            done
            if (( !${#unresolved[@]} )); then
                if (( repair_ok )); then
                    _ok '已修复目标软件包。'
                    return 0
                fi
                _warn '目标软件包已无异常，但修复命令返回非 0，请核对系统包状态。'
                return 1
            fi
            _warn "自动修复未成功，目标软件包仍有异常：${unresolved[*]}。"
            if [[ $kind == existing ]]; then
                printf '    是否改为卸载 %s？ [y/N]: ' "${unresolved[*]}" >&"$tty_fd"
                if IFS= read -r choice <&"$tty_fd" && [[ $choice == [yY] ]]; then
                    _purge_broken_pkgs "${unresolved[@]}"
                    return $?
                fi
            fi
            return 1
            ;;
        2)
            if [[ $kind == existing ]]; then
                _purge_broken_pkgs "${broken[@]}"
                return $?
            fi
            ;;
        3 | '' | 0 | [qQ])
            _warn "已跳过处理$label：${broken[*]}（后续可手动修复）。"
            return 1
            ;;
        esac
        printf '    请输入上述选项编号。\n' >&"$tty_fd"
    done
)

# Return 0 after recovery, 1 after a diagnosis, or 2 if dpkg has no broken packages.
_handle_apt_broken_state() {
    local broken_status package kind=existing
    local -a candidates=() newly_pending=()
    if ! broken_status=$(_list_broken_dpkg_pkgs); then
        _warn '无法读取 dpkg 软件包状态，请手动排查。'
        return 1
    fi
    [[ $broken_status ]] || return 2
    while IFS= read -r package; do
        [[ $package ]] || continue
        if [[ ! ${pre_broken_map[$package]+yes} ]]; then
            newly_pending+=("$package")
        elif [[ ! ${handled_broken_map[$package]+yes} ]]; then
            candidates+=("$package")
        fi
    done <<<"$broken_status"

    if (( ${#candidates[@]} )); then
        if (( ${#newly_pending[@]} )); then
            _info "另有本轮待配置组件：${newly_pending[*]}，处理完原有损坏包后将自动配置。"
        fi
    else
        kind=pending
        for package in "${newly_pending[@]}"; do
            [[ ${handled_broken_map[$package]+yes} ]] || candidates+=("$package")
        done
        (( ${#candidates[@]} )) || return 1
    fi

    if _handle_broken_dpkg_pkgs "$kind" "${candidates[@]}"; then
        if [[ $kind == existing ]] && (( ${#newly_pending[@]} )); then
            _pkg_logged '配置本轮待配置组件' dpkg --configure -a || :
        fi
        return 0
    fi
    broken_status=$(_list_broken_dpkg_pkgs) || broken_status=$(printf '%s\n' "${candidates[@]}")
    for package in "${candidates[@]}"; do
        if [[ $'\n'$broken_status$'\n' == *$'\n'"$package"$'\n'* ]]; then
            handled_broken_map[$package]=1
        fi
    done
    return 1
}

_install_apt_pkgs() {
    local description=$1 apt_rc recovery_rc retried=0
    shift
    while :; do
        apt_rc=0
        DEBIAN_FRONTEND=noninteractive _run_logged "$description" _run_with_timeout 120 \
            "$cmd" "${options[@]}" install -y --no-remove "$@" </dev/null || apt_rc=$?
        mapfile -t remaining < <(_missing_pkgs "${requested[@]}")
        (( apt_rc )) || return 0

        check_dpkg=1
        recovery_rc=0
        _handle_apt_broken_state || recovery_rc=$?
        mapfile -t remaining < <(_missing_pkgs "${requested[@]}")
        if (( recovery_rc == 2 && ${#remaining[@]} )); then
            _warn "APT 退出码 $apt_rc，仍缺少组件：${remaining[*]}（详情见安装日志）。"
        fi
        (( recovery_rc == 0 && !retried && ${#remaining[@]} )) || return 0

        retried=1
        description='安装剩余组件'
        set -- "${remaining[@]}"
    done
}

install_pkg() {
    local package broken_status= check_dpkg=0 note=
    local -a requested=("$@") missing remaining required installed
    local -A pre_broken_map=() handled_broken_map=()
    local -a options=(-o Acquire::http::Timeout=10 -o Acquire::https::Timeout=10 -o Acquire::Retries=1)
    mapfile -t missing < <(_missing_pkgs "$@")
    if (( !${#missing[@]} )); then
        _ok '阶段完成：系统依赖已全部就绪（无需额外安装）'
        return 0
    fi

    if broken_status=$(_list_broken_dpkg_pkgs); then
        while IFS= read -r package; do
            [[ ! $package ]] || pre_broken_map[$package]=1
        done <<<"$broken_status"
    else
        _warn '无法读取安装前的 dpkg 软件包状态，异常包仅尝试配置和修复。'
    fi
    _info "安装缺失组件：${missing[*]}"
    _install_apt_pkgs '安装当前缺失组件' "${missing[@]}"

    if (( ${#remaining[@]} )); then
        check_dpkg=1
        _info "更新软件源索引后重试安装剩余组件：${remaining[*]}"
        _pkg_logged '更新软件源索引' "$cmd" "${options[@]}" update -y || :
        _install_apt_pkgs '重新安装剩余组件' "${remaining[@]}"
        if (( ${#remaining[@]} )); then
            _info "逐个尝试安装剩余组件：${remaining[*]}"
            for package in "${remaining[@]}"; do
                [[ $(_missing_pkgs "$package") ]] || continue
                _install_apt_pkgs "安装 $package" "$package"
            done
        fi
    fi

    if [[ $(_missing_pkgs jq) && ! $(_missing_pkgs ca-certificates wget) ]]; then
        if download jq && _run_logged '设置备用 jq 的权限' chmod 0755 -- "$jq_file" &&
            _run_logged '安装备用 jq' mv -f -- "$jq_file" /usr/bin/jq; then
            hash -r
        else
            _warn '备用 jq 安装失败。'
        fi
    fi
    mapfile -t required < <(_missing_pkgs ca-certificates wget tar curl iproute2 util-linux jq)
    if (( check_dpkg )); then
        if ! broken_status=$(_list_broken_dpkg_pkgs); then
            note='无法复核 dpkg 软件包状态'
        elif [[ $broken_status ]]; then
            note="仍存在损坏包：${broken_status//$'\n'/ }"
        fi
    fi
    if (( ${#required[@]} )); then
        _fail "阶段失败：缺少可用的必需组件 ${required[*]}${note:+（$note）}。"
        return 1
    fi
    mapfile -t remaining < <(_missing_pkgs "$@")
    if (( ${#remaining[@]} )); then
        note+="${note:+，}可选组件缺失：${remaining[*]}"
    fi
    if [[ $note ]]; then
        _warn "阶段完成：必需依赖已就绪（$note）"
    else
        for package in "${missing[@]}"; do
            [[ $(_missing_pkgs "$package") ]] || installed+=("$package")
        done
        _ok "阶段完成：系统依赖已就绪（已安装：${installed[*]}）"
    fi
}

# download file with progress
download() {
    local link name output url response reason status=0
    case $1 in
    core)
        name=$is_core_name
        if [[ ! $is_core_ver ]]; then
            _info "正在检查 $name 最新版本..."
            url="https://api.github.com/repos/${is_core_repo}/releases/latest?v=$RANDOM"
            local api_file=$tmpdir/release.json
            if command -v curl >/dev/null; then
                _run_logged "查询最新核心版本：$url" _run_with_timeout 12 curl -fsSL --connect-timeout 5 --max-time 10 --retry 1 -o "$api_file" "$url" && response=$(<"$api_file") || response=
            else
                _run_logged "查询最新核心版本：$url" _run_with_timeout 12 wget -nv --dns-timeout=5 --connect-timeout=5 --read-timeout=5 --tries=2 -O "$api_file" "$url" && response=$(<"$api_file") || response=
            fi
            rm -f -- "$api_file"
            is_core_ver=$(jq -er '.tag_name | select(type == "string" and test("^v[0-9]+(\\.[0-9]+)+$"))' <<<"$response" 2>>"$install_log") || {
                _fail "获取 ${name} 最新版本失败（详情见安装日志）。"
                return 1
            }
        fi
        name+=" $is_core_ver"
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
        name='jq 1.7.1'
        output=$jq_file
        ;;
    esac

    _info "下载 ${name}..."
    _log_write "下载 ${name}：$link"
    _wget -t 3 --dns-timeout=10 --connect-timeout=10 --read-timeout=30 -c "$link" -O "$output.part" || status=$?
    if (( status )); then
        case $status in
        3) reason='读写下载文件失败' ;;
        4) reason='网络连接失败' ;;
        5) reason='HTTPS 证书校验失败' ;;
        6) reason='身份验证失败' ;;
        7) reason='协议错误' ;;
        8) reason='服务器返回错误' ;;
        124 | 137) reason='下载超时或被终止' ;;
        *) reason='下载命令执行失败' ;;
        esac
        _fail "${name} 下载失败：$reason（wget 退出码 $status）。"
        return 1
    fi
    if [[ ! -s $output.part ]] || ! _run_logged "保存 ${name} 下载文件" mv -f -- "$output.part" "$output"; then
        _fail "${name} 下载文件为空或无法保存（详情见安装日志）。"
        return 1
    fi
    _ok "${name} 下载完成"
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
    if [[ ${1-} != ok ]]; then
        [[ ! ${1-} ]] || _fail "阶段失败：$1"
        printf '\n%b 安装未完成。最近的安装日志：\n' "$is_err" >&2
        awk 'NF { lines[count++ % 8] = $0 } END {
            for (i = (count > 8 ? count - 8 : 0); i < count; i++) print "    " lines[i % 8]
        }' "$install_log" >&2
        printf '  完整日志：%s\n  反馈问题：https://github.com/%s/issues\n' "$install_log" "$is_sh_repo" >&2
        exit 1
    fi
    rm -rf -- "$tmpdir" || warn "无法清理安装临时目录：$tmpdir"
    exit 0
}

_initialize_default_node() {
    is_dont_show_info=1 _run_logged '创建默认节点并同步验证服务' add reality || return 1
    info
}

# main
main() {
    pass_args "$@"

    local os_version_id= os_rc=0 os_diag=
    if [[ ! -r /etc/os-release ]]; then
        err "无法读取 /etc/os-release。此安装器仅支持 Debian 11/12/13（Bullseye/Bookworm/Trixie）。"
    fi
    os_version_id=$(
        unset ID VERSION_ID
        . /etc/os-release 2>/dev/null || exit 2
        case ${ID-}:${VERSION_ID-} in
        debian:11 | debian:12 | debian:13)
            printf '%s\n' "$VERSION_ID"
            exit 0
            ;;
        esac
        printf 'ID=%s，VERSION_ID=%s\n' "${ID:-<空>}" "${VERSION_ID:-<空>}"
        exit 1
    ) || os_rc=$?
    if (( os_rc == 2 )); then
        err "无法解析 /etc/os-release。此安装器仅支持 Debian 11/12/13（Bullseye/Bookworm/Trixie）。"
    elif (( os_rc != 0 )); then
        os_diag=${os_version_id//$'\n'/\\n}
        err "此安装器仅支持 Debian 11/12/13（Bullseye/Bookworm/Trixie），当前检测结果：${os_diag}。"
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

    local tmpdir install_log core_archive script_archive jq_file sh_src_dir core_src_dir staged_core node_info
    local border='====================================================' core_source script_source core_version_output version_label
    tmpdir=$(mktemp -d) || err '无法创建安装临时目录。'
    install_log=$tmpdir/install.log
    if ! (umask 077; : >"$install_log"); then
        printf '  %b✗ 无法创建安装日志：%s%b\n' "$red" "$install_log" "$none" >&2
        exit 1
    fi
    core_archive=$tmpdir/core.tar.gz
    script_archive=$tmpdir/code.tar.gz
    jq_file=$tmpdir/jq

    printf '%s\n  sing-box 安装程序 (Debian %s)\n%s\n' "$border" "$os_version_id" "$border"
    if [[ $proxy ]]; then
        _info '下载将使用指定的代理。'
        export https_proxy=$proxy
    fi

    _step 1 6 '检查并安装系统依赖'
    install_pkg "${is_pkg[@]}" || exit_and_del_tmpdir

    _step 2 6 '下载 sing-box 核心与管理脚本'
    if [[ $is_core_file ]]; then
        core_archive=$is_core_file
        core_source="本地核心包 ${is_core_file##*/}"
        [[ -s $core_archive ]] || exit_and_del_tmpdir '本地核心包为空或无法读取。'
        _info "使用本地核心包：$is_core_file"
    else
        download core || exit_and_del_tmpdir '无法取得 sing-box 核心。'
        core_source="sing-box $is_core_ver"
    fi
    if [[ $local_install ]]; then
        sh_src_dir=$PWD
        script_source=本地管理脚本
        _info "使用本地管理脚本：$sh_src_dir"
    else
        download sh || exit_and_del_tmpdir '无法取得管理脚本包。'
        sh_src_dir=$tmpdir/sh
        script_source=管理脚本包
    fi
    _ok "阶段完成：已取得 $core_source 和$script_source。"

    _step 3 6 '校验脚本包并检测网络'
    if [[ ! $local_install ]]; then
        _run_logged '准备脚本解包目录' mkdir -p -- "$sh_src_dir" &&
            _run_logged '解压管理脚本包' tar zxf "$script_archive" -C "$sh_src_dir" ||
            exit_and_del_tmpdir '无法解压管理脚本包。'
    fi
    local required
    for required in install.sh "$is_core.sh" src/bbr.sh src/caddy.sh src/core.sh src/dns.sh \
        src/download.sh src/help.sh src/init.sh src/log.sh src/public-ip.sh src/systemd.sh; do
        if [[ ! -s $sh_src_dir/$required || ! -f $sh_src_dir/$required || -L $sh_src_dir/$required ]] ||
            ! _run_logged "检查 $required 语法" bash -n "$sh_src_dir/$required"; then
            exit_and_del_tmpdir "脚本包不完整或语法无效（$required）。"
        fi
    done
    local fn
    for fn in src/core.sh:with_conf_lock src/core.sh:_remove_legacy_aliases src/core.sh:_link_script_commands \
        src/core.sh:_ensure_shared_tls src/core.sh:add src/core.sh:info src/bbr.sh:_bbr_ensure_on_install \
        src/systemd.sh:install_service src/public-ip.sh:get_ip_dual src/public-ip.sh:get_ip; do
        _run_logged "检查入口函数 $fn" grep -Eq "^[[:blank:]]*${fn#*:}[[:blank:]]*\([[:blank:]]*\)" \
            "$sh_src_dir/${fn%:*}" || exit_and_del_tmpdir "脚本包版本与当前安装器不匹配（$fn）。"
    done
    _run_logged '检查 BBR 安装返回契约' grep -Eq 'is_bbr_install_diag=' "$sh_src_dir/src/bbr.sh" ||
        exit_and_del_tmpdir '脚本包版本过旧，与当前安装器不匹配。'
    _run_logged '加载公网 IP 探测脚本' . "$sh_src_dir/src/public-ip.sh" || exit_and_del_tmpdir '无法加载公网 IP 探测脚本。'

    _info '正在获取公网 IP...'
    # Stage 1 already handled package installation and any broken dpkg state.
    cmd= _run_logged '探测公网 IP' get_ip_dual || exit_and_del_tmpdir '未获取到公网 IPv4 或 IPv6。'
    _ok "阶段完成：脚本包校验通过，IPv4 ${is_ipv4:-无} / IPv6 ${is_ipv6:-无}。"

    _step 4 6 '部署程序与系统服务'
    core_src_dir=$tmpdir/core
    _run_logged '准备核心解包目录' mkdir -p -- "$core_src_dir" &&
        _run_logged '解压核心包' tar zxf "$core_archive" --strip-components 1 -C "$core_src_dir" &&
        [[ -f $core_src_dir/$is_core ]] || exit_and_del_tmpdir '无法解压核心包或包内没有 sing-box 核心。'

    if ! _run_logged '启用系统时间同步' timedatectl set-ntp true; then
        is_ntp_on=1
        _warn '无法启用系统时间同步，将继续部署。'
    fi
    _run_logged '创建部署目录' mkdir -p -- "$is_sh_dir" "$is_core_dir/bin" "$is_log_dir" "$is_conf_dir" &&
        _run_logged '部署管理脚本' cp -rf -- "$sh_src_dir/install.sh" "$sh_src_dir/$is_core.sh" "$sh_src_dir/src" "$is_sh_dir" ||
        exit_and_del_tmpdir '无法部署管理脚本。'
    staged_core=$(mktemp "$is_core_dir/bin/.install.XXXXXX" 2>>"$install_log") || exit_and_del_tmpdir '无法暂存核心程序。'
    if ! { _run_logged '暂存核心程序' cp -f -- "$core_src_dir/$is_core" "$staged_core" &&
        _run_logged '设置核心程序权限' chmod 0755 -- "$staged_core" &&
        _run_logged '发布核心程序' mv -fT -- "$staged_core" "$is_core_bin"; }; then
        _run_logged '清理核心暂存文件' rm -f -- "$staged_core" || _warn "无法清理核心暂存文件：$staged_core"
        exit_and_del_tmpdir '无法部署核心程序。'
    fi
    if [[ $is_core_file ]]; then
        core_version_output=$("$is_core_bin" version 2>>"$install_log") || exit_and_del_tmpdir '无法读取本地核心版本。'
        _log_write "$core_version_output"
        read -r _ _ version_label _ <<<"$core_version_output"
        is_core_ver=${version_label:+v${version_label#v}}
    fi

    _run_logged '加载服务部署脚本' load systemd.sh &&
        _run_logged '安装并启用 systemd 服务' install_service "$is_core" || exit_and_del_tmpdir '无法安装并启用 systemd 服务。'
    _ok "阶段完成：sing-box${is_core_ver:+ $is_core_ver}、管理脚本与 systemd 服务已部署。"

    _step 5 6 '配置 BBR 拥塞控制'
    local diag_line
    if _run_logged '加载 BBR 检查脚本' load bbr.sh && _run_logged '检查并配置 BBR' _bbr_ensure_on_install; then
        if [[ ${is_bbr_install_result:-0}:$is_bbr_status == 0:ok ]]; then
            _ok "阶段完成：BBR $is_bbr_summary。"
        else
            case ${is_bbr_install_result:-0}:$is_bbr_status in
            2:* | *:unsupported) _warn '阶段完成：当前环境不支持 BBR，继续安装。' ;;
            *) _warn '阶段完成：BBR 自动开启或修复未通过，继续安装。' ;;
            esac
            local -A shown_bbr_diag=()
            while IFS= read -r diag_line; do
                [[ $diag_line && ! ${shown_bbr_diag[$diag_line]+yes} ]] || continue
                shown_bbr_diag[$diag_line]=1
                _info "$diag_line"
            done <<<"${is_bbr_install_diag:-BBR $is_bbr_summary}"
        fi
    else
        _warn '阶段完成：无法加载或运行 BBR 检查，继续安装。'
    fi

    _step 6 6 '初始化默认节点并验证服务'
    _run_logged '加载节点管理脚本' load core.sh || exit_and_del_tmpdir '无法加载节点管理脚本。'
    is_new_install=1
    if [[ (-d $is_sh_bin && ! -L $is_sh_bin) || (-d ${is_sh_bin%/*}/sb && ! -L ${is_sh_bin%/*}/sb) ]]; then
        exit_and_del_tmpdir "命令入口路径被目录占用：$is_sh_bin 或 ${is_sh_bin%/*}/sb。"
    fi
    _run_logged '设置管理脚本权限' chmod +x -- "$is_sh_dir/$is_core.sh" &&
        _run_logged '准备共享 TLS 证书与私钥' _ensure_shared_tls &&
        ( _run_logged '清理旧版命令别名' _remove_legacy_aliases ) ||
        exit_and_del_tmpdir '无法准备共享 TLS 或管理脚本入口。'
    node_info=$(with_conf_lock _initialize_default_node 2>>"$install_log") ||
        exit_and_del_tmpdir '默认节点初始化或服务启动检查未通过。'
    ( _run_logged '发布 sb 与 sing-box 命令入口' _link_script_commands ) || exit_and_del_tmpdir '无法发布命令入口。'
    _ok '阶段完成：共享 TLS 证书、默认节点、服务启动与 sb/sing-box 入口均已就绪。'
    printf '%s\n\n' "$node_info"
    _ok '安装完成！随时运行 sb 进入管理菜单。'
    exit_and_del_tmpdir ok
}

# start.
main "$@"
