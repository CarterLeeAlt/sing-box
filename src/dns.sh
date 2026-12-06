is_dns_list=(
    1.1.1.1
    8.8.8.8
    h3://dns.google/dns-query
    h3://cloudflare-dns.com/dns-query
    h3://family.cloudflare-dns.com/dns-query
    set
    none
)
dns_set() {
    local is_dns_new= is_dns_use dns_type dns_server dns_port dns_path
    if [[ $(printf '1.12.0\n%s\n' "$is_core_ver" | sort -V | head -n1) == 1.12.0 ]]; then
        is_dns_new=1
    fi
    is_tmp_list=("${is_dns_list[@]}")
    ask list is_dns_use null "\n请选择 DNS:\n" || return 0
    if [[ $is_dns_use == set ]]; then
        ask string is_dns_use "请输入 DNS: " || return 0
    fi
    if [[ $is_dns_use == "none" ]]; then
        with_conf_lock update_config_json '.dns={}' || return 1
    else
        dns_set_server "$is_dns_use" || {
            err 'DNS 地址无效。请输入 IPv4、IPv6 或 tcp/udp/tls/https/quic/h3 URL（带端口的 IPv6 须加方括号）。'
            return 1
        }
        if [[ $is_dns_new ]]; then
            with_conf_lock update_config_json --arg type "$dns_type" --arg server "$dns_server" \
                --argjson port "${dns_port:-null}" --arg path "$dns_path" '
                .dns.servers=[
                    ({type:$type,server:$server,domain_resolver:"local"}
                     + (if $port == null then {} else {server_port:$port} end)
                     + (if $path == "" then {} else {path:$path} end)),
                    {tag:"local",type:"local"}
                ]' || return 1
        else
            with_conf_lock update_config_json --arg server "$is_dns_use" \
                '.dns.servers=[{address:$server,address_resolver:"local"},{tag:"local",address:"local"}]' || return 1
        fi
    fi
    _manage_bg restart
    msg "\n已更新 DNS 为: $(_green "$is_dns_use")\n"
}

dns_set_server() {
    local rest authority domain
    local bracketed='^\[([^]]+)\](:([0-9]+))?$' endpoint='^([^:]+)(:([0-9]+))?$'
    local path_pattern="^/([A-Za-z0-9._~!\$&'()*+,;=:@/-]|%[0-9A-Fa-f]{2})*$"
    dns_type=udp dns_server=$1 dns_port= dns_path=
    if [[ $1 != *://* ]]; then
        _is_ipv4 "$dns_server" || normalize_ipv6 "$dns_server" >/dev/null
        return
    fi

    dns_type=${1%%://*}
    dns_type=${dns_type,,}
    case $dns_type in
    tcp | udp | tls | https | quic | h3) ;;
    *) return 1 ;;
    esac
    rest=${1#*://}
    authority=${rest%%/*}
    if [[ $rest == */* ]]; then
        dns_path=/${rest#*/}
        [[ ( $dns_type == https || $dns_type == h3 ) && $dns_path =~ $path_pattern ]] || return 1
    fi
    if [[ $authority =~ $bracketed ]]; then
        dns_server=${BASH_REMATCH[1]} dns_port=${BASH_REMATCH[3]}
        normalize_ipv6 "$dns_server" >/dev/null || return 1
    elif [[ $authority =~ $endpoint ]]; then
        dns_server=${BASH_REMATCH[1]} dns_port=${BASH_REMATCH[3]}
        domain=${dns_server%.}
        if ! _is_ipv4 "$dns_server" && {
            [[ $domain =~ ^[0-9.]+$ ]] ||
                { ! is_test domain "$domain" && [[ ! $domain =~ ^[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?$ ]]; }
        }; then
            return 1
        fi
    else
        return 1
    fi
    if [[ $dns_port ]]; then
        dns_port=${dns_port#"${dns_port%%[!0]*}"}
        is_test port "$dns_port" || return 1
    fi
}
