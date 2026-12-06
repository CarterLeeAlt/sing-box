get_latest_version() {
    local name url response
    case $1 in
    core)
        name=$is_core_name
        url="https://api.github.com/repos/${is_core_repo}/releases/latest?v=$RANDOM"
        ;;
    sh)
        name="$is_core_name 脚本"
        url="https://api.github.com/repos/$is_sh_repo/releases/latest?v=$RANDOM"
        ;;
    caddy)
        name="Caddy"
        url="https://api.github.com/repos/$is_caddy_repo/releases/latest?v=$RANDOM"
        ;;
    esac
    printf '正在检查 %s 最新版本...\n' "$name" >&2
    local api_file
    api_file=$(mktemp) || {
        err "获取 ${name} 最新版本失败."
        return 1
    }
    if command -v curl >/dev/null 2>&1; then
        _run_with_timeout 12 curl -fsSL --connect-timeout 5 --max-time 10 --retry 1 -o "$api_file" "$url" && response=$(<"$api_file") || response=
    else
        _run_with_timeout 12 wget -q --dns-timeout=5 --connect-timeout=5 --read-timeout=5 --tries=2 -O "$api_file" "$url" && response=$(<"$api_file") || response=
    fi
    rm -f -- "$api_file"
    if command -v jq >/dev/null 2>&1; then
        latest_ver=$(jq -er '.tag_name | select(type == "string" and test("^v[0-9]+(\\.[0-9]+)+$"))' <<<"$response" 2>/dev/null) || latest_ver=
    else
        latest_ver=$(grep -m1 -oE '"tag_name"[[:space:]]*:[[:space:]]*"v[0-9]+(\.[0-9]+)+"' <<<"$response" | grep -oE 'v[0-9]+(\.[0-9]+)+') || latest_ver=
    fi
    if [[ ! $latest_ver ]]; then
        err "获取 ${name} 最新版本失败."
        return 1
    fi
}
_cleanup_download_dir() {
    if [[ ${sh_backup-} && -d $sh_backup && ! -e $is_sh_dir ]]; then
        if ! mv -T -- "$sh_backup" "$is_sh_dir"; then
            keep_backup=1
            err "无法还原旧脚本，备份位于 $sh_backup。"
        fi
    fi
    [[ ${keep_backup-} ]] || rm -rf -- "$tmpdir"
}

download() (
    local latest_ver=$2 tmpdir name tmpfile link staging_parent archive_name download_failed=0
    if [[ ! $latest_ver ]]; then
        get_latest_version "$1" || return 1
    fi
    case $1 in
    core)
        staging_parent=${is_core_bin%/*}
        name=$is_core_name
        archive_name=$is_core.tar.gz
        link="https://github.com/${is_core_repo}/releases/download/${latest_ver}/${is_core}-${latest_ver:1}-linux-${is_arch}.tar.gz"
        ;;
    sh)
        staging_parent=${is_sh_dir%/*}
        name="$is_core_name 脚本"
        archive_name=sh.tar.gz
        link="https://github.com/${is_sh_repo}/releases/download/${latest_ver}/code.tar.gz"
        ;;
    caddy)
        staging_parent=${is_caddy_bin%/*}
        name=Caddy
        archive_name=caddy.tar.gz
        link="https://github.com/${is_caddy_repo}/releases/download/${latest_ver}/caddy_${latest_ver:1}_linux_${is_arch}.tar.gz"
        ;;
    *) return 1 ;;
    esac
    # Stage on the destination filesystem so mv replaces names instead of copying over them.
    tmpdir=$(mktemp -d "$staging_parent/.download.XXXXXX") || {
        err "无法创建下载临时目录."
        return 1
    }
    local keep_backup= sh_backup=
    trap '_cleanup_download_dir' EXIT
    trap 'exit 130' INT
    trap 'exit 143' TERM
    trap 'exit 129' HUP
    tmpfile=$tmpdir/$archive_name
    if ! download_file; then
        download_failed=1
    else
        case $1 in
        core)
            mkdir -- "$tmpdir/core" &&
                tar zxf "$tmpfile" --strip-components 1 -C "$tmpdir/core" &&
                [[ -f $tmpdir/core/$is_core && -x $tmpdir/core/$is_core && ! -L $tmpdir/core/$is_core ]] &&
                chmod 0755 -- "$tmpdir/core/$is_core" && mv -fT -- "$tmpdir/core/$is_core" "$is_core_bin"
            ;;
        sh)
            if _replace_script_dir; then
                declare -F _ensure_core_stop_timeout >/dev/null 2>&1 && { _ensure_core_stop_timeout || :; }
                true
            else
                false
            fi
            ;;
        caddy)
            tar zxf "$tmpfile" -C "$tmpdir" &&
                [[ -f $tmpdir/caddy && ! -L $tmpdir/caddy ]] &&
                chmod 0755 -- "$tmpdir/caddy" && mv -fT -- "$tmpdir/caddy" "$is_caddy_bin"
            ;;
        esac && return 0
    fi
    if (( !download_failed )); then
        err "下载或安装 ${name} 失败."
    fi
    return 1
)

_replace_script_dir() {
    local staged=$tmpdir/sh backup=$tmpdir/sh.previous required
    mkdir -- "$staged" && tar zxf "$tmpfile" -C "$staged" || return 1
    for required in install.sh "$is_core.sh" src/bbr.sh src/caddy.sh src/core.sh src/dns.sh \
        src/download.sh src/help.sh src/init.sh src/log.sh src/public-ip.sh src/systemd.sh; do
        if [[ ! -s $staged/$required || ! -f $staged/$required || -L $staged/$required ]] ||
            ! bash -n "$staged/$required"; then
            err "脚本包缺少必需文件或语法无效：$required。"
            return 1
        fi
    done
    chmod 0755 -- "$staged/$is_core.sh" || return 1
    sh_backup=$backup
    mv -T -- "$is_sh_dir" "$backup" || {
        sh_backup=
        return 1
    }
    if ! mv -T -- "$staged" "$is_sh_dir"; then
        if ! mv -T -- "$backup" "$is_sh_dir"; then
            keep_backup=1
            err "无法还原旧脚本，备份位于 $backup。"
        fi
        sh_backup=
        return 1
    fi
    if ! _link_script_commands; then
        if ! mv -T -- "$is_sh_dir" "$staged" || ! mv -T -- "$backup" "$is_sh_dir"; then
            keep_backup=1
            err "无法还原旧脚本，备份位于 $backup。"
        fi
        sh_backup=
        return 1
    fi
    sh_backup=
}
download_file() {
    local -a progress
    local status=0 reason tool
    printf '正在下载 %s...\n' "$name"
    if command -v wget >/dev/null 2>&1; then
        tool=wget
        progress=(-q)
        if [[ -t 2 ]] && [[ $(wget --help 2>&1) == *--show-progress* ]]; then
            progress+=(--show-progress --progress=bar:force:noscroll)
        fi
        _run_with_timeout 180 wget "${progress[@]}" -t 3 --dns-timeout=10 --connect-timeout=10 --read-timeout=30 -c "$link" -O "$tmpfile" || status=$?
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
            err "下载 ${name} 失败：${reason}（${tool} 退出码 ${status}）。"
            return 1
        fi
    elif command -v curl >/dev/null 2>&1; then
        tool=curl
        progress=(-fsL)
        if [[ -t 2 ]]; then
            progress=(-fSL -#)
        fi
        _run_with_timeout 180 curl "${progress[@]}" --connect-timeout 10 --max-time 180 --retry 2 -C - "$link" -o "$tmpfile" || status=$?
        if (( status )); then
            case $status in
            6 | 7) reason='网络连接或域名解析失败' ;;
            22) reason='服务器返回 HTTP 错误' ;;
            28 | 124 | 137) reason='下载超时或被终止' ;;
            35 | 51 | 58 | 60) reason='HTTPS 证书或 TLS 校验失败' ;;
            *) reason='下载命令执行失败' ;;
            esac
            err "下载 ${name} 失败：${reason}（${tool} 退出码 ${status}）。"
            return 1
        fi
    else
        err '缺少 wget 或 curl，无法下载文件。'
        return 1
    fi
    if [[ ! -s $tmpfile ]]; then
        err "下载 ${name} 失败：下载文件为空。"
        return 1
    fi
}
