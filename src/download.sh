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
        _run_with_timeout 12 wget --no-check-certificate -q --dns-timeout=5 --connect-timeout=5 --read-timeout=5 --tries=2 -O "$api_file" "$url" && response=$(<"$api_file") || response=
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
download() {
    local latest_ver=$2 tmpdir name tmpfile link
    if [[ ! $latest_ver ]]; then
        get_latest_version "$1" || return 1
    fi
    tmpdir=$(mktemp -d) || {
        err "无法创建下载临时目录."
        return 1
    }
    case $1 in
    core)
        name=$is_core_name
        tmpfile=$tmpdir/$is_core.tar.gz
        link="https://github.com/${is_core_repo}/releases/download/${latest_ver}/${is_core}-${latest_ver:1}-linux-${is_arch}.tar.gz"
        download_file && tar zxf "$tmpfile" --strip-components 1 -C "$is_core_dir/bin" && chmod +x "$is_core_bin"
        ;;
    sh)
        name="$is_core_name 脚本"
        tmpfile=$tmpdir/sh.tar.gz
        link="https://github.com/${is_sh_repo}/releases/download/${latest_ver}/code.tar.gz"
        if download_file && tar zxf "$tmpfile" -C "$is_sh_dir" && chmod +x "$is_sh_bin" "${is_sh_bin%/*}/sb"; then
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
        download_file && tar zxf "$tmpfile" -C "$tmpdir" && cp -f "$tmpdir/caddy" "$is_caddy_bin" && chmod +x "$is_caddy_bin"
        ;;
    esac
    local status=$?
    rm -rf -- "$tmpdir"
    if (( status != 0 )); then
        err "下载或安装 ${name} 失败."
        return 1
    fi
}
download_file() {
    printf '正在下载 %s...\n' "$name"
    if command -v wget >/dev/null 2>&1; then
        _run_with_timeout 180 wget --no-check-certificate -t 3 --dns-timeout=10 --connect-timeout=10 --read-timeout=30 -c "$link" -O "$tmpfile" && [[ -s $tmpfile ]]
    elif command -v curl >/dev/null 2>&1; then
        _run_with_timeout 180 curl -fSL --connect-timeout 10 --max-time 180 --retry 2 -C - "$link" -o "$tmpfile" && [[ -s $tmpfile ]]
    else
        return 1
    fi
}
