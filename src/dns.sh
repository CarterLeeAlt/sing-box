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
    if [[ $(echo -e "1.11.99\n$is_core_ver" | sort -V | head -n1) == '1.11.99' ]]; then
        is_dns_new=1
    fi
    is_tmp_list=("${is_dns_list[@]}")
    ask list is_dns_use null "\n请选择 DNS:\n" || return 0
    if [[ $is_dns_use == set ]]; then
        ask string is_dns_use "请输入 DNS: " || return 0
    fi
    is_dns_use_bak=$is_dns_use
    if [[ $is_dns_use == "none" ]]; then
        update_config_json '.dns={}' || return 1
    else
        if [[ $is_dns_new ]]; then
            dns_set_server "$is_dns_use" || return 1
            update_config_json --arg type "$is_dns_type" --arg server "$is_dns_use" \
                '.dns.servers=[{type:$type,server:$server,domain_resolver:"local"},{tag:"local",type:"local"}]' || return 1
        else
            update_config_json --arg server "$is_dns_use" \
                '.dns.servers=[{address:$server,address_resolver:"local"},{tag:"local",address:"local"}]' || return 1
        fi
    fi
    manage restart &
    msg "\n已更新 DNS 为: $(_green $is_dns_use_bak)\n"
}
dns_set_server() {
    if [[ $(grep '://' <<<$1) ]]; then
        is_tmp_dns_set=($(awk -F '://|/' '{print $1, $2}' <<<${1,,}))
        case ${is_tmp_dns_set[0]} in
        tcp | udp | tls | https | quic | h3)
            is_dns_use=${is_tmp_dns_set[1]}
            is_dns_type=${is_tmp_dns_set[0]}
            ;;
        *)
            err "无法识别 DNS 类型!"
            return 1
            ;;
        esac
    else
        is_dns_use=$1
        is_dns_type=udp
    fi
}
