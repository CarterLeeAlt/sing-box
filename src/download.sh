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
    local latest_ver=$2 tmpdir name tmpfile link staging_parent
    if [[ ! $latest_ver ]]; then
        get_latest_version "$1" || return 1
    fi
    case $1 in
    core) staging_parent=${is_core_bin%/*} ;;
    sh) staging_parent=${is_sh_dir%/*} ;;
    caddy) staging_parent=${is_caddy_bin%/*} ;;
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
    case $1 in
    core)
        name=$is_core_name
        tmpfile=$tmpdir/$is_core.tar.gz
        link="https://github.com/${is_core_repo}/releases/download/${latest_ver}/${is_core}-${latest_ver:1}-linux-${is_arch}.tar.gz"
        download_file && mkdir -- "$tmpdir/core" &&
            tar zxf "$tmpfile" --strip-components 1 -C "$tmpdir/core" &&
            [[ -f $tmpdir/core/$is_core && -x $tmpdir/core/$is_core && ! -L $tmpdir/core/$is_core ]] &&
            chmod 0755 -- "$tmpdir/core/$is_core" && mv -fT -- "$tmpdir/core/$is_core" "$is_core_bin"
        ;;
    sh)
        name="$is_core_name 脚本"
        tmpfile=$tmpdir/sh.tar.gz
        link="https://github.com/${is_sh_repo}/releases/download/${latest_ver}/code.tar.gz"
        if download_file && _replace_script_dir; then
            declare -F _ensure_core_stop_timeout >/dev/null 2>&1 && { _ensure_core_stop_timeout || :; }
            true
        else
            false
        fi
        ;;
    caddy)
        name="Caddy"
        tmpfile=$tmpdir/caddy.tar.gz
        # https://github.com/caddyserver/caddy/releases/download/v2.6.4/caddy_2.6.4_linux_amd64.tar.gz
        link="https://github.com/${is_caddy_repo}/releases/download/${latest_ver}/caddy_${latest_ver:1}_linux_${is_arch}.tar.gz"
        download_file && tar zxf "$tmpfile" -C "$tmpdir" &&
            [[ -f $tmpdir/caddy && ! -L $tmpdir/caddy ]] &&
            chmod 0755 -- "$tmpdir/caddy" && mv -fT -- "$tmpdir/caddy" "$is_caddy_bin"
        ;;
    esac
    if (( $? != 0 )); then
        err "下载或安装 ${name} 失败."
        return 1
    fi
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
    printf '正在下载 %s...\n' "$name"
    if command -v wget >/dev/null 2>&1; then
        _run_with_timeout 180 wget -t 3 --dns-timeout=10 --connect-timeout=10 --read-timeout=30 -c "$link" -O "$tmpfile" && [[ -s $tmpfile ]]
    elif command -v curl >/dev/null 2>&1; then
        _run_with_timeout 180 curl -fSL --connect-timeout 10 --max-time 180 --retry 2 -C - "$link" -o "$tmpfile" && [[ -s $tmpfile ]]
    else
        return 1
    fi
}
