_write_caddy_config() {
    local target=$1 temporary
    temporary=$(mktemp -- "${target}.XXXXXX") || return 1
    if cat >"$temporary" && chmod 0644 -- "$temporary" && mv -fT -- "$temporary" "$target"; then
        return 0
    fi
    rm -f -- "$temporary"
    return 1
}

caddy_config() {
    local is_caddy_site_file=$is_caddy_conf/${host}.conf upstream
    case $1 in
    new)
        mkdir -p "$is_caddy_dir/sites" "$is_caddy_conf" || return 1
        _write_caddy_config "$is_caddyfile" <<-EOF
# don't edit this file #
# for more info, see https://233boy.com/$is_core/caddy-auto-tls/
# 不要编辑这个文件 #
# 更多相关请阅读此文章: https://233boy.com/$is_core/caddy-auto-tls/
# https://caddyserver.com/docs/caddyfile/options
{
  admin off
  http_port $is_http_port
  https_port $is_https_port
}
import $is_caddy_conf/*.conf
import $is_caddy_dir/sites/*.conf
EOF
        return
        ;;
    proxy)
        _write_caddy_config "${is_caddy_site_file}.add" <<<"
reverse_proxy https://$proxy_site {
        header_up Host {upstream_hostport}
}"
        return
        ;;
    h2) upstream=h2c://127.0.0.1:$port ;;
    ws | httpupgrade) upstream=127.0.0.1:$port ;;
    *) return 1 ;;
    esac
    if [[ ! -f ${is_caddy_site_file}.add ]]; then
        _write_caddy_config "${is_caddy_site_file}.add" <<<"# see https://233boy.com/$is_core/caddy-auto-tls/" || return 1
    fi
    _write_caddy_config "$is_caddy_site_file" <<<"
${host}:${is_https_port} {
    reverse_proxy ${path} $upstream
    import ${is_caddy_site_file}.add
}"
}
