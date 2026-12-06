#!/bin/bash

protocol_list=(
    TUIC
    Trojan
    Hysteria2
    VMess-WS
    VMess-TCP
    VMess-HTTP
    VMess-QUIC
    Shadowsocks
    VMess-H2-TLS
    VMess-WS-TLS
    VLESS-H2-TLS
    VLESS-WS-TLS
    Trojan-H2-TLS
    Trojan-WS-TLS
    VMess-HTTPUpgrade-TLS
    VLESS-HTTPUpgrade-TLS
    Trojan-HTTPUpgrade-TLS
    VLESS-REALITY
    VLESS-HTTP2-REALITY
    Direct
    Socks
)
ss_method_list=(
    aes-128-gcm
    aes-256-gcm
    chacha20-ietf-poly1305
    xchacha20-ietf-poly1305
    2022-blake3-aes-128-gcm
    2022-blake3-aes-256-gcm
    2022-blake3-chacha20-poly1305
)
mainmenu=(
    "添加配置"
    "更改配置"
    "查看配置"
    "删除配置"
    "运行管理"
    "更新"
    "卸载"
    "帮助"
    "其他"
    "关于"
)
info_list=(
    "协议 (protocol)"
    "地址 (address)"
    "端口 (port)"
    "用户ID (id)"
    "传输协议 (network)"
    "伪装类型 (type)"
    "伪装域名 (host)"
    "路径 (path)"
    "传输层安全 (TLS)"
    "应用层协议协商 (Alpn)"
    "密码 (password)"
    "加密方式 (encryption)"
    "链接 (URL)"
    "目标地址 (remote addr)"
    "目标端口 (remote port)"
    "流控 (flow)"
    "SNI (serverName)"
    "指纹 (Fingerprint)"
    "公钥 (Public key)"
    "用户名 (Username)"
    "跳过证书验证 (allowInsecure)"
    "拥塞控制算法 (congestion_control)"
)
change_list=(
    "更改协议"
    "更改端口"
    "更改域名"
    "更改路径"
    "更改密码"
    "更改 UUID"
    "更改加密方式"
    "更改目标地址"
    "更改目标端口"
    "更改密钥"
    "更改 SNI (serverName)"
    "更改伪装网站"
    "更改用户名 (Username)"
)
servername_list=(
    www.amazon.com
    www.ebay.com
    www.paypal.com
    www.cloudflare.com
    dash.cloudflare.com
    aws.amazon.com
)

is_random_port_min=20000
is_random_port_max=32767

msg() {
    echo -e "$@"
}

get_uuid() {
    tmp_uuid=$("$is_core_bin" generate uuid)
}

_rand_chars() {
    local result
    # head closes the pipe once it has enough bytes, so only the length matters.
    result=$(LC_ALL=C tr -dc "$1" </dev/urandom | head -c "$2") || :
    if [[ ! $result || ${#result} != "$2" ]]; then
        err "无法生成 $2 位随机字符串。"
        return 1
    fi
    printf '%s\n' "$result"
}

_random_ss_method() {
    local index
    index=$(shuf -i 4-6 -n 1) && [[ $index == [4-6] ]] || return 1
    printf '%s\n' "${ss_method_list[index]}"
}

_random_servername() {
    local index
    index=$(shuf -i "0-$((${#servername_list[@]} - 1))" -n 1) &&
        [[ $index == 0 || $index =~ ^[1-9][0-9]{0,8}$ ]] && (( index < ${#servername_list[@]} )) || return 1
    printf '%s\n' "${servername_list[index]}"
}

get_port() {
    local attempt
    load_used_ports || return 1
    for ((attempt = 0; attempt < 233; attempt++)); do
        if tmp_port=$(shuf -i "${is_random_port_min}-${is_random_port_max}" -n 1) &&
            [[ $tmp_port =~ ^[1-9][0-9]{4}$ ]] &&
            (( tmp_port >= is_random_port_min && tmp_port <= is_random_port_max )) &&
            [[ $tmp_port != "$port" ]] && ! is_test port_used "$tmp_port"; then
            return 0
        fi
    done
    err "在 ${is_random_port_min}–${is_random_port_max} 内尝试 233 次仍未找到可用端口，请检查端口占用。"
    return 1
}

_validate_reality_keypair() {
    local LC_ALL=C
    [[ $1 =~ ^[A-Za-z0-9_-]{43}$ && $2 =~ ^[A-Za-z0-9_-]{43}$ && $1 != "$2" ]]
}

get_pbk() {
    local keys line value
    is_private_key= is_public_key=
    if keys=$("$is_core_bin" generate reality-keypair); then
        while IFS= read -r line; do
            value=${line#*:}
            value=${value//[[:space:]]/}
            case $line in
            'PrivateKey:'*) is_private_key=$value ;;
            'PublicKey:'*) is_public_key=$value ;;
            esac
        done <<<"$keys"
    fi
    if ! _validate_reality_keypair "$is_private_key" "$is_public_key"; then
        err '生成 REALITY 密钥对失败。'
        return 1
    fi
}

show_list() {
    local index=0 item
    for item in "$@"; do
        printf '  %2d) %s\n' "$((++index))" "$item"
    done
}

is_test() {
    case $1 in
    number)
        [[ $2 =~ ^[1-9][0-9]{0,8}$ ]]
        ;;
    port)
        [[ $2 =~ ^[1-9][0-9]{0,4}$ ]] && (( $2 <= 65535 ))
        ;;
    port_used)
        is_port_used "$2"
        ;;
    domain)
        [[ ${#2} -le 253 && $2 =~ ^([A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?\.)+[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?$ ]]
        ;;
    path)
        [[ $2 =~ ^/[A-Za-z0-9_/-]*[A-Za-z0-9_]$ ]]
        ;;
    uuid)
        [[ $2 =~ ^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$ ]]
        ;;
    esac

}

load_used_ports() {
    [[ $is_used_port_loaded ]] && return 0
    is_used_port=
    local sockets config saved_ports
    if ! sockets=$(ss -tuln); then
        err '无法检测监听端口，请检查 iproute2 提供的 ss。'
        return 1
    fi
    is_used_port=$(awk '$5 ~ /:[0-9]+$/ {sub(/^.*:/, "", $5); print $5}' <<<"$sockets")
    _list_deletable_configs
    for config in "${is_deletable_configs[@]}"; do
        if ! saved_ports=$(_read_config_json "$is_conf_dir/$config" '
            .inbounds[]?.listen_port | select(type == "number")'); then
            err "无法检测配置 $config 中的监听端口。"
            return 1
        fi
        [[ ! $saved_ports ]] || is_used_port+=$'\n'"$saved_ports"
    done
    # Also reserve Caddy's configured ports while its service is stopped.
    if [[ $is_caddy ]]; then
        is_used_port+=$'\n'"$is_http_port"$'\n'"$is_https_port"$'\n'"${is_caddy_https_port:-}"
        local site
        for site in "$is_caddy_conf"/*.conf; do
            [[ -f $site ]] || continue
            is_used_port+=$'\n'$(awk '/^[^[:space:]#]+:[0-9]+[[:space:]]*\{/ {sub(/^.*:/, "", $1); print $1}' "$site")
        done
    fi
    is_used_port_loaded=1
}

is_port_used() {
    [[ $1 && $'\n'$is_used_port$'\n' == *$'\n'"$1"$'\n'* ]]
}

# ask input a string or pick a option for list.
ask() {
    local ask_set opt_msg opt_prompt item
    local -a options=()
    case $1 in
    set_ss_method)
        options=("${ss_method_list[@]}")
        opt_msg='\n请选择加密方式：\n'
        ask_set=ss_method
        ;;
    set_protocol)
        options=("${protocol_list[@]}")
        opt_msg='\n请选择协议：\n'
        ask_set=is_new_protocol
        ;;
    set_change_list)
        for item in "${is_can_change[@]}"; do
            options+=("${change_list[item]}")
        done
        opt_msg='\n请选择更改：\n'
        ask_set=is_change_str
        ;;
    string)
        ask_set=$2
        opt_prompt=$3
        ;;
    list)
        ask_set=$2
        if (( ${#is_tmp_list[@]} )); then
            options=("${is_tmp_list[@]}")
            unset is_tmp_list
        else
            read -r -a options <<<"$3"
        fi
        opt_msg=$4
        ;;
    get_config_file)
        options=("${is_deletable_configs[@]}")
        opt_msg='\n请选择配置：\n'
        ask_set=is_config_file
        ;;
    mainmenu)
        options=("${mainmenu[@]}")
        ask_set=is_main_pick
        ;;
    esac
    [[ ! $opt_msg ]] || msg "$opt_msg"
    if (( ${#options[@]} )); then
        if [[ $1 == mainmenu ]]; then
            opt_prompt="请选择 [\e[91m1-${#options[@]}\e[0m]（回车、0 或 q 退出）："
        else
            show_list "${options[@]}"
            opt_prompt="请选择 [\e[91m1-${#options[@]}\e[0m]（回车、0 或 q 返回）："
        fi
    fi
    while :; do
        printf '\n%b' "$opt_prompt"
        read -r REPLY || return 1
        [[ $REPLY ]] || return 1
        if (( ${#options[@]} )); then
            [[ $REPLY != 0 && ${REPLY,,} != q ]] || return 1
            if is_test number "$REPLY" && (( REPLY <= ${#options[@]} )); then
                printf -v "$ask_set" '%s' "${options[REPLY - 1]}"
                return 0
            fi
            msg "$is_err 请输入有效编号。"
            continue
        fi
        case $ask_set in
        port | is_new_port | door_port)
            if ! is_test port "$REPLY"; then
                msg "$is_err 请输入 1–65535 内的端口。"
                continue
            fi
            if [[ $ask_set != door_port ]]; then
                if [[ ! ( $ask_set == is_new_port && $is_caddy && $host && ( $REPLY == "$is_https_port" || $REPLY == "${is_caddy_https_port:-443}" ) ) ]]; then
                    load_used_ports || return 1
                    if is_test port_used "$REPLY"; then
                        msg "$is_err 端口 $REPLY 已被占用。"
                        continue
                    fi
                fi
            fi
            ;;
        path)
            is_test path "$REPLY" || { msg "$is_err 请输入有效路径，例如 /example。"; continue; }
            ;;
        uuid)
            is_test uuid "$REPLY" || { msg "$is_err 请输入有效的 UUID。"; continue; }
            ;;
        host)
            is_test domain "$REPLY" || { msg "$is_err 请输入有效的域名。"; continue; }
            REPLY=${REPLY,,}
            ;;
        y)
            [[ $REPLY == [yY] ]]
            return
            ;;
        esac
        printf -v "$ask_set" '%s' "$REPLY"
        return 0
    done
}

# create file
create() {
    case $1 in
    server)
        _set_config_name
        _check_config_destination || return 1
        local tmp_json previous_json
        tmp_json=$(mktemp "${is_conf_dir}/.tmp.XXXXXX") || {
            err "无法写入配置文件: $is_json_file"
            return 1
        }
        if ! _write_node_json >"$tmp_json" || [[ ! -s $tmp_json ]]; then
            rm -f -- "$tmp_json"
            err "无法生成配置文件: $is_config_name"
            return 1
        fi
        if ! "$is_core_bin" check -c "$tmp_json"; then
            rm -f -- "$tmp_json"
            err "配置 $is_config_name 未通过 sing-box 校验。"
            return 1
        fi
        if [[ $is_change && $is_config_name == "$is_config_file" && $is_caddy && $host ]]; then
            previous_json=$tmp_json.previous
            if ! ln -PT -- "$is_json_file" "$previous_json"; then
                rm -f -- "$tmp_json"
                err "无法保留待更改的配置 $is_config_name。"
                return 1
            fi
        fi
        if [[ $is_change && $is_config_name == "$is_config_file" ]]; then
            mv -fT -- "$tmp_json" "$is_json_file"
        else
            # Publish the complete file without replacing a concurrently created node.
            ln -T -- "$tmp_json" "$is_json_file"
        fi
        local saved_status=$?
        if [[ -f $tmp_json ]]; then
            rm -f -- "$tmp_json"
        fi
        if (( saved_status != 0 )); then
            [[ ! $previous_json ]] || rm -f -- "$previous_json"
            err "无法保存配置文件: $is_json_file"
            return 1
        fi
        if [[ $is_new_install ]]; then
            if ! create config.json; then
                rm -f -- "$is_json_file" || warn "无法清理未完成的节点 $is_json_file。"
                err "无法创建主配置 $is_config_json。"
                return 1
            fi
            if ! manage restart; then
                systemctl stop "$is_core" || warn "无法停止启动失败的 $is_core 服务。"
                rm -f -- "$is_json_file" || warn "无法清理未完成的节点 $is_json_file。"
                err "$is_core 首次启动未通过检查。"
                return 1
            fi
        fi
        local need_caddy_restart=0
        if [[ $is_caddy && $host ]]; then
            if ! create caddy "$net"; then
                if [[ $previous_json ]]; then
                    mv -fT -- "$previous_json" "$is_json_file" || warn "原节点配置保存在 $previous_json。"
                else
                    rm -f -- "$is_json_file"
                fi
                err "无法写入 $host 的 Caddy 站点配置。"
                return 1
            fi
            [[ ! $previous_json ]] || rm -f -- "$previous_json"
            need_caddy_restart=1
        fi
        if [[ $is_change && $is_config_file != "$is_config_name" ]]; then
            _cleanup_replaced_config "$is_config_file" "$old_host" "$host"
        fi
        is_config_saved=1
        if (( need_caddy_restart )); then
            _manage_bg restart caddy
        fi
        # restart core
        if [[ ! $is_new_install ]]; then
            _manage_bg restart
        fi
        ;;
    caddy)
        load caddy.sh || return 1
        if [[ $is_install_caddy ]]; then
            caddy_config new || return 1
        fi
        if [[ ! -f $is_caddyfile ]] || ! grep -Fq "$is_caddy_conf" "$is_caddyfile"; then
            msg "import $is_caddy_conf/*.conf" >>"$is_caddyfile" || return 1
        fi
        mkdir -p "$is_caddy_conf" && caddy_config "$2" || return 1
        ;;
    config.json)
        is_log='log:{output:"/var/log/'$is_core'/access.log",level:"info","timestamp":true}'
        is_dns='dns:{}'
        is_ntp='ntp:{"enabled":true,"server":"time.apple.com"},'
        if [[ -f $is_config_json ]]; then
            [[ $(jq .ntp.enabled $is_config_json) != "true" ]] && is_ntp=
        else
            [[ ! $is_ntp_on ]] && is_ntp=
        fi
        is_outbounds='outbounds:[{tag:"direct",type:"direct"}]'
        is_server_config_json=$(jq "{$is_log,$is_dns,$is_ntp$is_outbounds}" <<<{})
        [[ $is_server_config_json ]] && printf '%s\n' "$is_server_config_json" >"$is_config_json" || return 1
        ;;
    esac
}

# change config file
change() {
    local is_change=1 is_dont_show_info=1 old_host is_new_port proxy_site
    info || return 1
    old_host=$host
    is_dont_show_info=
    ask set_change_list || return 0
    case ${is_can_change[REPLY - 1]} in
    0)
        local previous_protocol=$is_new_protocol
        ask set_protocol || return 0
        [[ $is_new_protocol != "$previous_protocol" ]] || return 0
        unset host path uuid password ss_method ss_password is_socks_user is_socks_pass
        unset door_addr door_port is_private_key is_public_key is_servername
        if [[ $is_new_protocol == *-TLS ]]; then
            host=$old_host
        elif [[ $old_host ]]; then
            # A loopback port becomes a public listener after the protocol change.
            port=
        fi
        add "$is_new_protocol"
        return
        ;;
    1)
        ask string is_new_port "请输入新端口：" || return 0
        if [[ $is_caddy && $host ]]; then
            _set_config_name
            _check_config_destination || return 1
            is_https_port=$is_new_port
            load caddy.sh && caddy_config "$net" || return 1
            _manage_bg restart caddy
            info
            return 0
        fi
        port=$is_new_port
        ;;
    2)
        ask string host "请输入新域名：" || return 0
        ;;
    3)
        ask string path "请输入新路径：" || return 0
        ;;
    4)
        local password_field=password
        case $net in
        ss) password_field=ss_password ;;
        socks) password_field=is_socks_pass ;;
        esac
        ask string "$password_field" "请输入新密码：" || return 0
        ;;
    5)
        ask string uuid "请输入新 UUID：" || return 0
        ;;
    6)
        local previous_method=$ss_method
        ask set_ss_method || return 0
        if [[ $ss_method == 2022-* && $ss_method != "$previous_method" ]]; then
            ss_password=
        fi
        ;;
    7)
        ask string door_addr "请输入新目标地址：" || return 0
        ;;
    8)
        ask string door_port "请输入新目标端口：" || return 0
        ;;
    9)
        is_tmp_list=("自动生成新密钥对" "手动输入密钥对")
        ask list is_key_action || return 0
        case $REPLY in
        1) get_pbk || return 1 ;;
        2)
            ask string is_private_key "请输入新 Private key：" || return 0
            ask string is_public_key "请输入新 Public key：" || return 0
            if ! _validate_reality_keypair "$is_private_key" "$is_public_key"; then
                err '请提供两个不同的有效 REALITY 密钥。'
                return 1
            fi
            ;;
        esac
        ;;
    10)
        ask string is_servername "请输入新 SNI：" || return 0
        if ! is_test domain "$is_servername"; then
            err '请输入可用的 SNI 域名。'
            return 1
        fi
        ;;
    11)
        ask string proxy_site "请输入新的伪装网站（例如 example.com）：" || return 0
        proxy_site=${proxy_site#*://}
        proxy_site=${proxy_site%/}
        if ! is_test domain "$proxy_site"; then
            err '请输入可用的伪装网站域名。'
            return 1
        fi
        _set_config_name
        _check_config_destination || return 1
        load caddy.sh && caddy_config proxy || return 1
        _manage_bg restart caddy
        msg "已更新伪装网站为 $proxy_site。"
        return 0
        ;;
    12)
        ask string is_socks_user "请输入新用户名：" || return 0
        ;;
    esac
    add "$is_new_protocol"
}

_list_deletable_configs() {
    is_deletable_configs=()
    [[ -d $is_conf_dir ]] || return 0
    local file base
    while IFS= read -r -d '' file; do
        base=${file##*/}
        [[ $base == .tmp.* || $base =~ dynamic-port-.*-link ]] && continue
        is_deletable_configs+=("$base")
    done < <(find "$is_conf_dir" -maxdepth 1 -mindepth 1 \( -type f -o -type l \) -name '*.json' -print0 2>/dev/null | LC_ALL=C sort -z)
}

_read_config_json() {
    local file=$1 filter=$2
    [[ -f $file && -r $file && -s $file ]] || return 1
    jq -Rsr '
        gsub("(?<quoted>\"([^\"\\\\]|\\\\.)*\")|//[^\r\n]*"; .quoted // "")
        | fromjson | if type != "object" then error("not object") else . end
        | '"$filter" "$file"
}

_get_config_hosts() {
    [[ -e $1 || -L $1 ]] || return 0
    _read_config_json "$1" '
        .inbounds[]?.transport.headers.host? // empty | select(type == "string")
        | select((explode | all(. > 32 and . != 127)) and (contains("/") | not) and (contains("..") | not))' 2>/dev/null
}

_collect_remaining_hosts() {
    local cfg host_out cfg_host
    is_remaining_hosts_blob=$'\n'
    is_remaining_parse_failed=()
    _list_deletable_configs
    for cfg in "${is_deletable_configs[@]}"; do
        if ! host_out=$(_get_config_hosts "$is_conf_dir/$cfg"); then
            is_remaining_parse_failed+=("$cfg")
            continue
        fi
        while IFS= read -r cfg_host; do
            if [[ $cfg_host ]]; then
                is_remaining_hosts_blob+="$cfg_host"$'\n'
            fi
        done <<<"$host_out"
    done
    return 0
}

_remove_caddy_site_for_host() {
    local target_host=$1 quiet=${2:-0}
    local conf_file="$is_caddy_conf/$target_host.conf"
    local add_file="$is_caddy_conf/$target_host.conf.add"
    caddy_site_changed=0
    caddy_site_failed=0
    [[ $is_caddy && $target_host && $target_host != */* && $target_host != *..* && $target_host != *$'\n'* && $target_host != *$'\r'* ]] || return 0
    if [[ ${is_remaining_hosts_blob-} == *$'\n'"$target_host"$'\n'* ]]; then
        (( quiet )) || warn "域名 ($target_host) 仍被其他配置使用，保留 Caddy 站点配置。"
        return 0
    fi
    if [[ -f $conf_file || -L $conf_file ]]; then
        if rm -f -- "$conf_file" && [[ ! -e $conf_file && ! -L $conf_file ]]; then
            caddy_site_changed=1
        else
            caddy_site_failed=1
            return 1
        fi
    fi
    if [[ -f $add_file || -L $add_file ]]; then
        if rm -f -- "$add_file" && [[ ! -e $add_file && ! -L $add_file ]]; then
            caddy_site_changed=1
        else
            caddy_site_failed=1
            return 1
        fi
    fi
    return 0
}

_cleanup_replaced_config() {
    local old_file=$1 prev_host=$2 next_host=$3
    local caddy_site_changed=0 caddy_site_failed=0
    local is_remaining_hosts_blob=$'\n'
    local -a is_remaining_parse_failed=()
    if [[ -f $is_conf_dir/$old_file || -L $is_conf_dir/$old_file ]]; then
        rm -f -- "$is_conf_dir/$old_file"
    fi
    if [[ $is_caddy && $prev_host && $prev_host != "$next_host" ]]; then
        _collect_remaining_hosts
        if (( ${#is_remaining_parse_failed[@]} > 0 )); then
            warn "存在无法解析的剩余配置 (${is_remaining_parse_failed[*]})，保留旧域名 ($prev_host) 的 Caddy 站点配置。"
            return 0
        fi
        _remove_caddy_site_for_host "$prev_host" 1 || :
        if (( caddy_site_changed )); then
            need_caddy_restart=1
        fi
    fi
    return 0
}

_parse_multi_select() {
    local raw=$1 max=$2 trimmed lower normalized token start end n
    local -a tokens=() seen=()
    is_selected_indices=()
    trimmed=${raw#"${raw%%[![:space:]]*}"}
    trimmed=${trimmed%"${trimmed##*[![:space:]]}"}
    lower=${trimmed,,}
    if [[ -z $lower || $lower == 0 || $lower == q || $lower == quit || $lower == exit ]]; then
        return 2
    fi
    if [[ $lower == all ]]; then
        for ((n = 1; n <= max; n++)); do
            is_selected_indices+=("$n")
        done
        return 0
    fi
    local comma_norm=${trimmed//，/,}
    if [[ $comma_norm =~ (^,|,$|,[[:space:]]*,) ]]; then
        return 1
    fi
    normalized=${comma_norm//,/ }
    read -r -a tokens <<<"$normalized"
    (( ${#tokens[@]} > 0 )) || return 1
    for token in "${tokens[@]}"; do
        if [[ $token =~ ^([1-9][0-9]*)$ ]]; then
            (( ${#token} <= 9 && token >= 1 && token <= max )) || return 1
            seen[token]=1
        elif [[ $token =~ ^([1-9][0-9]*)-([1-9][0-9]*)$ ]]; then
            start=${BASH_REMATCH[1]}
            end=${BASH_REMATCH[2]}
            (( ${#start} <= 9 && ${#end} <= 9 && start >= 1 && start <= end && end <= max )) || return 1
            for ((n = start; n <= end; n++)); do
                seen[n]=1
            done
        else
            return 1
        fi
    done
    for ((n = 1; n <= max; n++)); do
        [[ ${seen[n]-} ]] && is_selected_indices+=("$n")
    done
    (( ${#is_selected_indices[@]} > 0 ))
}

_delete_config_files() {
    local cfg cfg_path cfg_host host_out h need_caddy_restart=0 caddy_site_changed=0 caddy_site_failed=0
    local seen_hosts_blob=$'\n' is_remaining_hosts_blob=$'\n'
    local -a deleted_files=() failed_files=() candidate_hosts=() file_hosts=() is_remaining_parse_failed=()
    for cfg in "$@"; do
        cfg_path=$is_conf_dir/$cfg
        if [[ ! -f $cfg_path && ! -L $cfg_path ]]; then
            failed_files+=("$cfg (文件不存在)")
            continue
        fi
        file_hosts=()
        if host_out=$(_get_config_hosts "$cfg_path"); then
            while IFS= read -r cfg_host; do
                [[ $cfg_host ]] && file_hosts+=("$cfg_host")
            done <<<"$host_out"
        elif [[ $is_caddy ]]; then
            warn "配置 ($cfg) 无法解析，跳过自动推断其关联 Caddy 站点。"
        fi
        if rm -f -- "$cfg_path" && [[ ! -e $cfg_path && ! -L $cfg_path ]]; then
            deleted_files+=("$cfg")
            for cfg_host in "${file_hosts[@]}"; do
                if [[ $seen_hosts_blob != *$'\n'"$cfg_host"$'\n'* ]]; then
                    seen_hosts_blob+="$cfg_host"$'\n'
                    candidate_hosts+=("$cfg_host")
                fi
            done
        else
            failed_files+=("$cfg (删除失败)")
        fi
    done
    if [[ $is_caddy ]] && (( ${#candidate_hosts[@]} > 0 )); then
        _collect_remaining_hosts
        if (( ${#is_remaining_parse_failed[@]} > 0 )); then
            warn "以下剩余配置无法解析，为避免误删在用站点，保留本次涉及的 Caddy 站点配置:"
            for cfg in "${is_remaining_parse_failed[@]}"; do
                printf '  - %s\n' "$cfg"
            done
        else
            for h in "${candidate_hosts[@]}"; do
                _remove_caddy_site_for_host "$h" 0 || :
                (( caddy_site_changed )) && need_caddy_restart=1
                (( caddy_site_failed )) && failed_files+=("Caddy 站点: $h (清理失败)")
            done
        fi
    fi
    if (( ${#deleted_files[@]} > 0 )); then
        if (( ${#deleted_files[@]} == 1 )); then
            printf '\n%b已删除: %s%b\n\n' "$green" "${deleted_files[0]}" "$none"
        else
            printf '\n%b已成功删除以下 %d 个配置:%b\n' "$green" "${#deleted_files[@]}" "$none"
            for cfg in "${deleted_files[@]}"; do
                printf '  - %s\n' "$cfg"
            done
            msg
        fi
        _manage_bg restart
    fi
    if (( need_caddy_restart )); then
        _manage_bg restart caddy
    fi
    if (( ${#failed_files[@]} > 0 )); then
        warn "以下 ${#failed_files[@]} 项清理失败:"
        for cfg in "${failed_files[@]}"; do
            printf '  - %s\n' "$cfg"
        done
    fi
    if (( ${#deleted_files[@]} > 0 )); then
        _list_deletable_configs
        if (( ${#is_deletable_configs[@]} == 0 )); then
            warn "当前配置目录为空! 因为你刚刚删除了最后一个配置文件."
        fi
    fi
    (( ${#failed_files[@]} == 0 && ${#deleted_files[@]} > 0 ))
}

# delete config(s).
del() {
    _list_deletable_configs
    if (( ${#is_deletable_configs[@]} == 0 )); then
        err "当前没有任何可删除的配置文件."
        return 1
    fi
    local -a selected_files=()
    local input parse_rc idx confirm cfg
    if (( ${#is_deletable_configs[@]} == 1 )); then
        selected_files=("${is_deletable_configs[0]}")
    else
        msg "\n请选择要删除的配置:\n"
        show_list "${is_deletable_configs[@]}"
        msg "\n支持单选(2)、多选(1 3 5 / 1,3,5)、区间(1-3)、全选(all)，直接回车或输入 0/q 取消"
        while :; do
            echo -ne "请选择 [\e[91m1-${#is_deletable_configs[@]}\e[0m]: "
            if ! read -r input && [[ -z $input ]]; then
                msg "\n已取消删除.\n"
                return 0
            fi
            parse_rc=0
            _parse_multi_select "$input" "${#is_deletable_configs[@]}" || parse_rc=$?
            if (( parse_rc == 2 )); then
                msg "\n已取消删除.\n"
                return 0
            elif (( parse_rc == 0 )); then
                selected_files=()
                for idx in "${is_selected_indices[@]}"; do
                    selected_files+=("${is_deletable_configs[idx - 1]}")
                done
                break
            fi
            msg "输入${is_err}，请输入有效编号(1-${#is_deletable_configs[@]})、多选(如 1 3 5 或 1,3-5)或 all"
        done
    fi
    msg "\n即将删除以下 ${#selected_files[@]} 个配置:"
    for cfg in "${selected_files[@]}"; do
        printf '  - %b%s%b\n' "$yellow" "$cfg" "$none"
    done
    echo -ne "\n确认删除以上 ${#selected_files[@]} 个配置? [y/N]: "
    confirm=
    if ! IFS= read -r confirm || [[ ! $confirm =~ ^[yY]$ ]]; then
        msg "\n已取消删除.\n"
        return 0
    fi
    _delete_config_files "${selected_files[@]}"
}

_remove_legacy_aliases() {
    if [[ -f /root/.bashrc ]]; then
        sed -i -E "\#^alias (sb|sing-box)=['\"]?${is_sh_bin}['\"]?\$#d" /root/.bashrc || {
            err '无法清理 /root/.bashrc 中旧版添加的 alias。'
            return 1
        }
    fi
}

_link_script_commands() {
    local target=$is_sh_dir/$is_core.sh sb_bin=${is_sh_bin%/*}/sb sb_created=
    if [[ (-d $sb_bin && ! -L $sb_bin) || (-d $is_sh_bin && ! -L $is_sh_bin) ]]; then
        err "无法发布命令入口：目标路径是目录。"
        return 1
    fi
    if [[ ! -L $sb_bin || $(readlink -- "$sb_bin") != "$target" ]]; then
        [[ -e $sb_bin || -L $sb_bin ]] || sb_created=1
        ln -sfT -- "$target" "$sb_bin" || return 1
    fi
    if [[ ! -L $is_sh_bin || $(readlink -- "$is_sh_bin") != "$target" ]]; then
        if ! ln -sfT -- "$target" "$is_sh_bin"; then
            [[ ! $sb_created ]] || rm -f -- "$sb_bin"
            return 1
        fi
    fi
}

_ensure_shared_tls() (
    local tls_tmp_dir lock_fd
    { exec {lock_fd}<"${is_tls_key%/*}"; } && flock "$lock_fd" || return 1
    if [[ ! -s $is_tls_cer || ! -s $is_tls_key ]]; then
        tls_tmp_dir=$(mktemp -d "${is_tls_key%/*}/.tls.XXXXXX") || return 1
        trap 'rm -rf -- "$tls_tmp_dir"' EXIT
        "$is_core_bin" generate tls-keypair tls -m 456 >"$tls_tmp_dir/pair" &&
            awk '/^-----BEGIN PRIVATE KEY-----$/,/^-----END PRIVATE KEY-----$/' "$tls_tmp_dir/pair" >"$tls_tmp_dir/key" &&
            awk '/^-----BEGIN CERTIFICATE-----$/,/^-----END CERTIFICATE-----$/' "$tls_tmp_dir/pair" >"$tls_tmp_dir/cer" &&
            grep -qx -- '-----BEGIN PRIVATE KEY-----' "$tls_tmp_dir/key" &&
            grep -qx -- '-----END PRIVATE KEY-----' "$tls_tmp_dir/key" &&
            grep -qx -- '-----BEGIN CERTIFICATE-----' "$tls_tmp_dir/cer" &&
            grep -qx -- '-----END CERTIFICATE-----' "$tls_tmp_dir/cer" &&
            chmod 0600 -- "$tls_tmp_dir/key" && chmod 0644 -- "$tls_tmp_dir/cer" || return 1
        # Publish the missing file last so an interrupted update can be retried.
        if [[ -s $is_tls_cer ]]; then
            mv -fT -- "$tls_tmp_dir/cer" "$is_tls_cer" && mv -fT -- "$tls_tmp_dir/key" "$is_tls_key"
        else
            mv -fT -- "$tls_tmp_dir/key" "$is_tls_key" && mv -fT -- "$tls_tmp_dir/cer" "$is_tls_cer"
        fi
    else
        chmod 0600 -- "$is_tls_key"
    fi
)

_with_optional_conf_lock() {
    if [[ -d $is_conf_dir ]]; then
        with_conf_lock "$@"
    else
        "$@"
    fi
}

_uninstall_files() {
    local remove_caddy=$1 service unit action output reload_caddy= failed=0
    local -a services=("$is_core") paths=("$is_core_dir" "$is_log_dir" "$is_sh_bin" "${is_sh_bin%/*}/sb")
    if [[ $remove_caddy ]]; then
        services+=(caddy)
        paths+=("$is_caddy_dir" "$is_caddy_bin")
    elif [[ $is_caddy && -d $is_caddy_conf ]]; then
        paths+=("$is_caddy_conf")
        reload_caddy=1
    fi
    printf '\n  正在停止服务并清理文件...\n'
    for service in "${services[@]}"; do
        unit=/lib/systemd/system/$service.service
        if [[ -f $unit ]] || systemctl cat "$service.service" &>/dev/null; then
            for action in stop disable; do
                if ! output=$(systemctl "$action" "$service" 2>&1); then
                    err "无法停止或禁用 $service 服务（systemctl $action）：$output"
                    return 1
                fi
            done
        fi
        paths+=("$unit")
    done
    if ! rm -rf -- "${paths[@]}"; then
        warn '部分安装文件未能删除。'
        failed=1
    fi
    if ! output=$(systemctl daemon-reload 2>&1); then
        warn "systemd 未能重新加载服务单元：$output"
        failed=1
    fi
    if [[ $reload_caddy ]] && ! output=$(systemctl try-restart caddy 2>&1); then
        warn "Caddy 未能重启以移除已清理的站点：$output"
        failed=1
    fi
    _remove_legacy_aliases || failed=1
    return "$failed"
}

uninstall() {
    local remove_caddy=
    if [[ $is_caddy ]]; then
        is_tmp_list=("卸载 $is_core_name（保留 Caddy 服务）" "卸载 $is_core_name 和 Caddy")
        ask list is_do_uninstall || return 0
        [[ $REPLY != 2 ]] || remove_caddy=1
    else
        ask string y "是否卸载 ${is_core_name}? [y/N]: " || return 0
    fi
    _with_optional_conf_lock _uninstall_files "$remove_caddy" || {
        err '卸载未完成，请检查以上错误。'
        return 1
    }
    local summary='已停止并禁用 sing-box 服务，已移除受管服务单元、核心、配置、脚本与日志。'
    if [[ $remove_caddy ]]; then
        summary='已停止并禁用 sing-box 与 Caddy 服务，已移除受管服务单元、程序、配置、脚本与日志。'
    elif [[ $is_caddy ]]; then
        summary+='已清理本脚本管理的 Caddy 站点。'
    fi
    printf '\n  %b✓ 卸载完成：%s%b\n' "$green" "$summary" "$none"
    if [[ -f /etc/sysctl.d/99-bbr.conf ]]; then
        printf '  系统 BBR 配置已保留（/etc/sysctl.d/99-bbr.conf）。\n'
    else
        printf '  未改动系统 BBR 配置。\n'
    fi
    return 10
}

# manage run status
manage() {
    local is_do is_do_msg is_do_name is_do_name_msg is_test_run attempt
    case $1 in
    1 | start)
        is_do=start
        is_do_msg=启动
        is_test_run=1
        ;;
    2 | stop)
        is_do=stop
        is_do_msg=停止
        ;;
    3 | restart)
        is_do=restart
        is_do_msg=重启
        is_test_run=1
        ;;
    *)
        is_do=$1
        is_do_msg=$1
        ;;
    esac
    case $2 in
    caddy)
        is_do_name=$2
        is_do_name_msg=Caddy
        ;;
    *)
        is_do_name=$is_core
        is_do_name_msg=$is_core_name
        ;;
    esac
    if systemctl "$is_do" "$is_do_name"; then
        [[ $is_test_run ]] || return 0
        local line pid1 pid2 restarts1 restarts2 has_restarts1 has_restarts2
        for ((attempt = 0; attempt <= 10; attempt++)); do
            if systemctl is-active --quiet "$is_do_name"; then
                if [[ $is_do_name == caddy ]]; then
                    return 0
                fi
                pid1= restarts1= has_restarts1=0
                while IFS= read -r line; do
                    case $line in
                    MainPID=*) pid1=${line#*=} ;;
                    NRestarts=*) restarts1=${line#*=}; has_restarts1=1 ;;
                    esac
                done < <(systemctl show -p MainPID -p NRestarts "$is_do_name" 2>/dev/null)
                sleep 0.5
                if systemctl is-active --quiet "$is_do_name"; then
                    pid2= restarts2= has_restarts2=0
                    while IFS= read -r line; do
                        case $line in
                        MainPID=*) pid2=${line#*=} ;;
                        NRestarts=*) restarts2=${line#*=}; has_restarts2=1 ;;
                        esac
                    done < <(systemctl show -p MainPID -p NRestarts "$is_do_name" 2>/dev/null)
                    if [[ $pid1 =~ ^[1-9][0-9]*$ && $pid2 == "$pid1" ]] &&
                        (( !has_restarts1 && !has_restarts2 || (has_restarts1 && has_restarts2) )) &&
                        [[ ( ! $restarts1 && ! $restarts2 ) || ( $restarts1 =~ ^[0-9]+$ && $restarts2 == "$restarts1" ) ]]; then
                        return 0
                    fi
                fi
                break
            fi
            (( attempt == 10 )) || sleep 0.2
        done
    fi
    if [[ ! $is_no_manage_msg ]]; then
        warn "($is_do_msg) $is_do_name_msg 失败"
        [[ ! $is_test_run ]] || show_service_failure "$is_do_name"
    fi
    return 1
}

show_service_failure() {
    _yellow "正在校验配置并查看 $1 服务日志..."
    if [[ $1 == caddy ]]; then
        "$is_caddy_bin" validate --config "$is_caddyfile"
    else
        "$is_core_bin" check -c "$is_config_json" -C "$is_conf_dir"
    fi
    journalctl -u "$1" -n 30 --no-pager
}

update_config_json() {
    local target temporary
    target=$(readlink -f -- "$is_config_json" 2>/dev/null) || target=$is_config_json
    if temporary=$(mktemp "${target}.XXXXXX"); then
        if cp -p -- "$target" "$temporary" &&
            jq "$@" "$target" >"$temporary" && [[ -s $temporary ]] &&
            "$is_core_bin" check -c "$temporary" -C "$is_conf_dir" &&
            mv -fT -- "$temporary" "$target"; then
            return 0
        fi
        rm -f -- "$temporary"
    fi
    err "无法更新配置文件: $is_config_json" >&2
    return 1
}

# add a config
add() {
    local answer is_install_caddy
    case $1 in
    '') ask set_protocol || return 0 ;;
    reality) is_new_protocol=VLESS-REALITY ;;
    *) is_new_protocol=$1 ;;
    esac
    _select_protocol || return 1
    if [[ $is_new_protocol == *-TLS ]]; then
        [[ $host ]] || ask string host '请输入域名：' || return 0
        _set_config_name
        _check_config_destination || return 1
        if [[ ! $is_change || $host != "$old_host" ]]; then
            get host-test || return 1
        fi
        if [[ ! $is_caddy ]]; then
            load_used_ports || return 1
            if is_test port_used 80 || is_test port_used 443; then
                get_port || return 1
                is_http_port=$tmp_port
                is_used_port+=$'\n'"$is_http_port"
                get_port || return 1
                is_https_port=$tmp_port
                is_used_port+=$'\n'"$is_https_port"
                warn "80 或 443 已被占用，Caddy 将使用 HTTP $is_http_port、HTTPS $is_https_port。"
                printf '是否继续？ [y/N]: '
                IFS= read -r answer && [[ $answer == [yY] ]] || return 0
            fi
            is_install_caddy=1
        fi
    elif [[ $net == direct ]]; then
        [[ $door_addr ]] || ask string door_addr '请输入目标地址：' || return 0
        [[ $door_port ]] || ask string door_port '请输入目标端口：' || return 0
    fi
    if [[ ! $port ]]; then
        get_port || return 1
        port=$tmp_port
    fi
    _generate_node_fields || return 1
    if [[ $is_install_caddy ]]; then
        get install-caddy || return 1
    fi
    create server || return 1
    [[ $is_new_install ]] || info
}

_select_protocol() {
    is_protocol=${is_new_protocol%%-*}
    is_protocol=${is_protocol,,}
    net=$is_protocol
    case $is_new_protocol in
    VMess-WS | VMess-WS-TLS | VLESS-WS-TLS | Trojan-WS-TLS) net=ws ;;
    VMess-HTTPUpgrade-TLS | VLESS-HTTPUpgrade-TLS | Trojan-HTTPUpgrade-TLS) net=httpupgrade ;;
    VMess-H2-TLS | VLESS-H2-TLS | Trojan-H2-TLS) net=h2 ;;
    VMess-TCP) net=tcp ;;
    VMess-HTTP) net=http ;;
    VMess-QUIC) net=quic ;;
    VLESS-REALITY | VLESS-HTTP2-REALITY) net=reality ;;
    Shadowsocks) net=ss ;;
    TUIC | Trojan | Hysteria2 | Direct | Socks) ;;
    *) err "无法识别协议 $is_new_protocol。"; return 1 ;;
    esac
}

_generate_node_fields() {
    local credential_charset='A-Za-z0-9'
    case $is_protocol in
    vmess | vless | tuic)
        if [[ ! $uuid ]]; then
            if ! get_uuid || ! is_test uuid "$tmp_uuid"; then
                err '无法生成随机 UUID。'
                return 1
            fi
            uuid=$tmp_uuid
        fi
        ;;
    esac
    case $is_protocol in
    tuic | trojan | hysteria2)
        [[ $password ]] || password=$(_rand_chars "$credential_charset" 20) || return 1
        ;;
    socks)
        [[ $is_socks_user ]] || is_socks_user=$(_rand_chars 'a-z0-9' 12) || return 1
        [[ $is_socks_pass ]] || is_socks_pass=$(_rand_chars "$credential_charset" 20) || return 1
        ;;
    shadowsocks)
        if [[ ! $ss_method ]] && ! ss_method=$(_random_ss_method); then
            err '无法随机选择 Shadowsocks 加密方式。'
            return 1
        fi
        if [[ ! $ss_password ]]; then
            if [[ $ss_method == 2022-* ]]; then
                ss_password=$(get ss2022) || return 1
            else
                ss_password=$(_rand_chars "$credential_charset" 20) || return 1
            fi
        fi
        ;;
    esac
    if [[ $net == reality ]]; then
        if [[ ! $is_servername ]] && ! is_servername=$(_random_servername); then
            err '无法随机选择 REALITY SNI。'
            return 1
        fi
        [[ $is_private_key ]] || get_pbk || return 1
    fi
    if [[ $host && ! $path ]]; then
        path=$(_rand_chars "$credential_charset" 16) || return 1
        path=/$path
    fi
}

_set_config_name() {
    is_config_name=$is_new_protocol-${host:-$port}.json
    is_json_file=$is_conf_dir/$is_config_name
}

_check_config_destination() {
    if [[ $host ]]; then
        local config config_hosts config_host
        _list_deletable_configs
        for config in "${is_deletable_configs[@]}"; do
            [[ ! $is_change || $config != "$is_config_file" ]] || continue
            if ! config_hosts=$(_get_config_hosts "$is_conf_dir/$config"); then
                err "无法检查 $config 中的域名，请修复或删除该配置后重试。"
                return 1
            fi
            while IFS= read -r config_host; do
                if [[ ${config_host,,} == "${host,,}" ]]; then
                    err "域名 $host 已由配置 $config 使用。每个域名只能对应一个 TLS 节点。"
                    return 1
                fi
            done <<<"$config_hosts"
        done
    fi
    if [[ -e $is_json_file || -L $is_json_file ]]; then
        if [[ ! $is_change || $is_config_name != "$is_config_file" ]]; then
            err "配置 $is_config_name 已存在，请通过「更改配置」菜单操作。"
            return 1
        fi
    fi
}

_write_node_json() {
    local listen=::
    [[ ! $host ]] || listen=127.0.0.1
    jq -n --arg name "$is_config_name" --arg protocol "$is_protocol" --arg net "$net" \
        --arg variant "$is_new_protocol" --arg listen "$listen" --argjson port "$port" \
        --arg uuid "$uuid" --arg password "$password" --arg host "$host" --arg path "$path" \
        --arg cert "$is_tls_cer" --arg key "$is_tls_key" --arg sni "$is_servername" \
        --arg private_key "$is_private_key" --arg public_key "$is_public_key" \
        --arg ss_method "$ss_method" --arg ss_password "$ss_password" \
        --arg socks_user "$is_socks_user" --arg socks_password "$is_socks_pass" \
        --arg door_addr "$door_addr" --argjson door_port "${door_port:-null}" '
        {enabled:true, key_path:$key, certificate_path:$cert} as $tls
        | {tag:$name, type:$protocol, listen:$listen, listen_port:$port}
        + (if $protocol == "tuic" then {users:[{uuid:$uuid,password:$password}],congestion_control:"bbr"}
           elif $protocol == "trojan" or $protocol == "hysteria2" then {users:[{password:$password}]}
           elif $net == "ss" then {method:$ss_method,password:$ss_password}
           elif $net == "socks" then {users:[{username:$socks_user,password:$socks_password}]}
           elif $net == "direct" then {override_port:$door_port,override_address:$door_addr}
           else {users:[{uuid:$uuid}]} end)
        + (if $net == "quic" or $net == "tuic" or $net == "hysteria2" then {tls:($tls + {alpn:["h3"]})}
           elif $net == "trojan" then {tls:$tls}
           elif $net == "reality" then {tls:{enabled:true,server_name:$sni,reality:{enabled:true,
               handshake:{server:$sni,server_port:443},private_key:$private_key,short_id:[""]}}}
           else {} end)
        | if $variant == "VLESS-REALITY" then .users[0].flow = "xtls-rprx-vision" else . end
        | if $net == "h2" or $variant == "VLESS-HTTP2-REALITY" then .transport.type = "http"
          elif $net == "ws" or $net == "httpupgrade" or $net == "http" or $net == "quic" then .transport.type = $net
          else . end
        | if $net == "ws" then .transport.early_data_header_name = "Sec-WebSocket-Protocol" else . end
        | if $host != "" then .transport += {path:$path,headers:{host:$host}} else . end
        | {inbounds:[.]}
        | if $net == "reality" and $public_key != "" then .outbounds = [{type:"direct"},{tag:("public_key_" + $public_key),type:"direct"}]
          else . end'
}

_read_node() {
    local raw
    local -a fields
    _list_deletable_configs
    case ${#is_deletable_configs[@]} in
    0) err '没有可用的配置。'; return 1 ;;
    1) is_config_file=${is_deletable_configs[0]} ;;
    *) ask get_config_file || return 1 ;;
    esac
    if ! raw=$(_read_config_json "$is_conf_dir/$is_config_file" '
        (.inbounds[0] | .type,.listen_port,(.users[0] | .uuid,.password,.username),.method,.password,
         .override_port,.override_address,(.transport | .type,.path,.headers.host),
         (.tls | .server_name,.reality.private_key)),
        ([.outbounds[]?.tag | strings | select(startswith("public_key_")) | ltrimstr("public_key_")][0])
        | . // ""'); then
        err "无法读取配置 $is_config_file。"
        return 1
    fi
    readarray -t fields <<<"$raw"
    local stored_protocol=${fields[0]} transport=${fields[9]} suffix site_port
    port=${fields[1]} uuid=${fields[2]} password=${fields[3]} is_socks_user=${fields[4]}
    ss_method=${fields[5]} ss_password=${fields[6]} door_port=${fields[7]} door_addr=${fields[8]}
    path=${fields[10]} host=${fields[11]} is_servername=${fields[12]}
    is_private_key=${fields[13]} is_public_key=${fields[14]}
    [[ $stored_protocol != socks ]] || is_socks_pass=$password
    case $stored_protocol in
    vmess) is_new_protocol=VMess ;;
    vless) is_new_protocol=VLESS ;;
    tuic) is_new_protocol=TUIC ;;
    hysteria2) is_new_protocol=Hysteria2 ;;
    *) is_new_protocol=${stored_protocol^} ;;
    esac
    case $transport in
    ws | quic) suffix=${transport^^} ;;
    httpupgrade) suffix=HTTPUpgrade ;;
    http) suffix=HTTP; [[ ! $host ]] || suffix=H2 ;;
    '') [[ $stored_protocol != vmess ]] || suffix=TCP ;;
    *) err "配置 $is_config_file 的传输方式 ($transport) 不受菜单支持。"; return 1 ;;
    esac
    if [[ $is_private_key ]]; then
        [[ $transport != http ]] || suffix=HTTP2
        suffix=${suffix:+$suffix-}REALITY
    elif [[ $host ]]; then
        is_test domain "$host" || { err "配置 $is_config_file 的域名无效。"; return 1; }
        suffix=$suffix-TLS
        if [[ $is_caddy && -f $is_caddy_conf/$host.conf ]]; then
            site_port=$(awk -v prefix="$host:" 'index($1, prefix) == 1 {print substr($1, length(prefix) + 1); exit}' "$is_caddy_conf/$host.conf")
            [[ ! $site_port ]] || is_https_port=$site_port
        elif ! [[ $is_caddy ]]; then
            is_https_port=$port
        fi
    fi
    is_new_protocol+=${suffix:+-$suffix}
    is_config_name=$is_config_file
    _select_protocol
}

# get config info
# or somes required args
get() {
    case $1 in
    host-test)
        local dns_status=0
        get ping || dns_status=$?
        if (( dns_status == 1 )); then
            printf '\n域名 %s 尚未解析到本机公网地址。请设置匹配的 A 或 AAAA 记录。\n' "$host"
            printf '服务器 IPv4：%s\n服务器 IPv6：%s\n' "${is_ipv4:-无}" "${is_ipv6:-无}"
            msg "\n如果使用 Cloudflare, 在 DNS 那; 关闭 (Proxy status / 代理状态), 即是 (DNS only / 仅限 DNS)"
            ask string y "解析完成后重试？ [y/N]: " || return 1
            dns_status=0
            get ping || dns_status=$?
        fi
        case $dns_status in
        0) return 0 ;;
        1) err "域名 ($host) 仍未解析到本机公网地址。" ;;
        2) err "域名 ($host) 的 DNS 网络查询失败，请检查网络连接及返回结果。" ;;
        3) err '未获取到服务器公网 IPv4 或 IPv6，请检查网络连接。' ;;
        esac
        return 1
        ;;
    ss2022)
        local key_size=32 key decoded
        [[ $ss_method != 2022-blake3-aes-128-gcm ]] || key_size=16
        if ! key=$("$is_core_bin" generate rand "$key_size" --base64) ||
            ! decoded=$(set -o pipefail; printf '%s' "$key" | base64 -d | wc -c) ||
            [[ ! $key =~ ^[A-Za-z0-9+/]+={0,2}$ ]] || (( decoded != key_size )); then
            err "无法生成 $key_size 字节的 Shadowsocks 2022 密钥。"
            return 1
        fi
        printf '%s\n' "$key"
        ;;
    ping)
        get_ip_dual || return 3
        msg "正在校验域名解析..."
        local dns_status=1 family_status
        if [[ $is_ipv4 ]]; then
            _host_dns_matches A 1 "$is_ipv4" && return 0
            family_status=$?
            (( family_status == 1 )) || dns_status=2
        fi
        if [[ $is_ipv6 ]]; then
            _host_dns_matches AAAA 28 "$is_ipv6" && return 0
            family_status=$?
            (( family_status == 1 )) || dns_status=2
        fi
        return "$dns_status"
        ;;
    install-caddy)
        _green "\n安装 Caddy 实现自动配置 TLS.\n"
        load download.sh || return 1
        download caddy || return 1
        load systemd.sh || return 1
        install_service caddy &>/dev/null || {
            err "安装 Caddy 服务失败."
            return 1
        }
        is_caddy=1
        _green "安装 Caddy 成功.\n"
        ;;
    reinstall)
        ask string y '重装将彻底清理当前 sing-box 的配置、节点、核心、脚本、日志、服务单元与旧命令别名（保留系统 BBR），并重新全新安装。是否继续？ [y/N]: ' || return 0
        local tmp_install remove_caddy= install_status=0
        if [[ $is_caddy ]] && ask string y '是否同时卸载 Caddy？（选 N 保留 Caddy 服务，但仍会删除 sing-box 管理的站点） [y/N]: '; then
            remove_caddy=1
        fi
        if ! tmp_install=$(mktemp); then
            err '无法创建重装所需的临时文件。'
            return 1
        fi
        if ! cp -- "$is_sh_dir/install.sh" "$tmp_install" || [[ ! -s $tmp_install ]]; then
            rm -f -- "$tmp_install"
            err '无法读取已安装的安装器，未执行清理。'
            return 1
        fi
        if _with_optional_conf_lock _uninstall_files "$remove_caddy"; then
            bash "$tmp_install" || install_status=$?
        else
            install_status=1
        fi
        rm -f -- "$tmp_install" || warn "无法清理重装临时文件 $tmp_install。"
        if (( install_status == 0 )); then
            return 10
        fi
        err "重装失败（退出码 $install_status），请检查以上输出。若清理已完成，可手动重试："
        printf 'curl -fL https://github.com/%s/raw/main/install.sh | bash\n' "$is_sh_repo" >&2
        return 1
        ;;
    test-run)
        if ! systemctl show -p LoadState "$is_core" &>/dev/null; then
            _yellow "\n无法执行测试, 请检查 systemctl 状态.\n"
            return 1
        fi
        local is_no_manage_msg=1 service service_name failed=0
        local -a services=("$is_core")
        [[ $is_caddy ]] && services+=(caddy)
        for service in "${services[@]}"; do
            service_name=$is_core_name
            [[ $service == caddy ]] && service_name=Caddy
            if systemctl is-active --quiet "$service"; then
                _green "\n$service_name 正在运行, 跳过测试\n"
            else
                _yellow "\n测试运行 $service_name ..\n"
                if manage start "$service"; then
                    _green "\n测试通过, 已启动 $service_name ..\n"
                else
                    failed=1
                    show_service_failure "$service"
                fi
            fi
        done
        return "$failed"
        ;;
    esac
}

_host_dns_matches() (
    local dns_type=$1 record_type=$2 expected_ip=$3 doh_file answers answer
    is_test domain "$host" || return 2
    local dns_url="https://one.one.one.one/dns-query?name=$host&type=$dns_type"
    if [[ $dns_type == AAAA ]]; then
        expected_ip=$(normalize_ipv6 "$expected_ip") || return 2
    fi
    doh_file=$(mktemp) || return 2
    trap 'rm -f -- "$doh_file"' EXIT
    if command -v curl >/dev/null 2>&1; then
        _run_with_timeout 9 curl -fsSL --connect-timeout 2 --max-time 4 --retry 1 \
            -H 'accept: application/dns-json' -o "$doh_file" "$dns_url" || return 2
    else
        _run_with_timeout 9 wget -q --dns-timeout=3 --connect-timeout=3 --read-timeout=3 --tries=2 \
            --header='accept: application/dns-json' -O "$doh_file" "$dns_url" || return 2
    fi
    [[ -s $doh_file && $(tr -dc '\0' <"$doh_file" | wc -c) -eq 0 ]] || return 2
    answers=$(jq -rs --argjson type "$record_type" '
        if length != 1 then error("invalid DNS response") else .[0] end
        | if .Status == 0 then
              (if .Answer == null then [] else .Answer end)
              | if type != "array" then error("invalid Answer type") else .[] end
              | select(type == "object" and .type == $type)
              | .data | select(type == "string" and (explode | all(. >= 32 and . != 127)))
          elif .Status == 3 then empty
          else error("resolver error") end
    ' "$doh_file" 2>/dev/null) || return 2
    while IFS= read -r answer; do
        if [[ $dns_type == AAAA ]]; then
            answer=$(normalize_ipv6 "$answer") || continue
        fi
        [[ $answer != "$expected_ip" ]] || return 0
    done <<<"$answers"
    return 1
)

_display_width() {
    local text=$1 chars=${#1}
    local LC_ALL=C
    printf '%d' $(( (${#text} + chars) / 2 ))
}

# show info
info() {
    if [[ ! $is_protocol ]]; then
        _read_node || return 1
    fi
    local is_addr=$host is_url= is_color=44 is_insecure is_type is_flow is_net_type is_vmess_url
    local i label spacing user_id url_password share_name="sing-box-${net}-${port}"
    local separator=----------------------------------------------------
    [[ ! $host ]] || share_name="sing-box-${net}-tls-${host}"
    local -a is_info_show is_info_str
    if [[ ! $is_dont_show_info && ! $host ]]; then
        if get_ip && [[ $ip ]]; then
            is_addr=$ip
            [[ $ip != *:* ]] || is_addr="[$ip]"
        else
            warn '无法获取公网 IP，仍可查看已保存的配置参数。'
        fi
    fi
    case $net in
    ws | tcp | h2 | quic | http*)
        if [[ $host ]]; then
            is_color=45
            is_can_change=(0 1 2 3 5)
            is_info_show=(0 1 2 3 4 6 7 8)
            user_id=$uuid
            if [[ $is_protocol == vmess ]]; then
                is_vmess_url=$(jq -cn --arg name "$share_name" --arg host "$host" --arg port "$is_https_port" \
                    --arg id "$uuid" --arg net "$net" --arg path "$path" \
                    '{v:2,ps:$name,add:$host,port:$port,id:$id,aid:"0",net:$net,host:$host,path:$path,tls:"tls"}')
                is_url=vmess://$(printf '%s' "$is_vmess_url" | base64 -w 0)
            else
                if [[ $is_protocol == trojan ]]; then
                    user_id=$password
                    is_can_change=(0 1 2 3 4)
                    is_info_show=(0 1 2 10 4 6 7 8)
                fi
                is_url="$is_protocol://$(jq -nr --arg id "$user_id" '$id | @uri')@$host:$is_https_port?encryption=none&security=tls&type=$net&host=$host&path=$path#$share_name"
            fi
            [[ $is_caddy ]] && is_can_change+=(11)
            is_info_str=("$is_protocol" "$is_addr" "$is_https_port" "$user_id" "$net" "$host" "$path" tls)
        else
            is_type=none
            is_can_change=(0 1 5)
            is_info_show=(0 1 2 3 4)
            local link_net=$net
            is_info_str=("$is_protocol" "$is_addr" "$port" "$uuid" "$net")
            [[ $net == "http" ]] && {
                link_net=tcp
                is_type=http
                is_info_show+=(5)
                is_info_str[4]=tcp
                is_info_str+=(http)
            }
            [[ $net == "quic" ]] && {
                is_insecure=1
                is_info_show+=(8 9 20)
                is_info_str+=(tls h3 true)
            }
            is_vmess_url=$(jq -cn --arg name "$share_name" --arg addr "$is_addr" --arg port "$port" \
                --arg id "$uuid" --arg net "$link_net" --arg type "$is_type" \
                '{v:2,ps:$name,add:$addr,port:$port,id:$id,aid:"0",net:$net,type:$type}
                 | if $net == "quic" then . + {tls:"tls",alpn:"h3"} else . end')
            is_url=vmess://$(printf '%s' "$is_vmess_url" | base64 -w 0)
        fi
        ;;
    ss)
        is_can_change=(0 1 4 6)
        is_info_show=(0 1 2 10 11)
        is_url="ss://$(printf '%s' "$ss_method:$ss_password" | base64 -w 0)@${is_addr}:${port}#$share_name"
        is_info_str=("$is_protocol" "$is_addr" "$port" "$ss_password" "$ss_method")
        ;;
    trojan)
        is_insecure=1
        is_can_change=(0 1 4)
        is_info_show=(0 1 2 10 4 8 20)
        url_password=$(jq -nr --arg value "$password" '$value | @uri')
        is_url="$is_protocol://$url_password@$is_addr:$port?type=tcp&security=tls&allowInsecure=1#$share_name"
        is_info_str=("$is_protocol" "$is_addr" "$port" "$password" tcp tls true)
        ;;
    hy*)
        is_can_change=(0 1 4)
        is_info_show=(0 1 2 10 8 9 20)
        url_password=$(jq -nr --arg value "$password" '$value | @uri')
        is_url="$is_protocol://$url_password@$is_addr:$port?alpn=h3&insecure=1#$share_name"
        is_info_str=("$is_protocol" "$is_addr" "$port" "$password" tls h3 true)
        ;;
    tuic)
        is_insecure=1
        is_can_change=(0 1 4 5)
        is_info_show=(0 1 2 3 10 8 9 20 21)
        url_password=$(jq -nr --arg value "$password" '$value | @uri')
        is_url="$is_protocol://$uuid:$url_password@$is_addr:$port?alpn=h3&allow_insecure=1&congestion_control=bbr#$share_name"
        is_info_str=("$is_protocol" "$is_addr" "$port" "$uuid" "$password" tls h3 true bbr)
        ;;
    reality)
        is_color=41
        is_can_change=(0 1 5 9 10)
        is_info_show=(0 1 2 3)
        is_info_str=("$is_protocol" "$is_addr" "$port" "$uuid")
        is_net_type=tcp
        if [[ $is_new_protocol == VLESS-HTTP2-REALITY ]]; then
            is_net_type=h2
        else
            is_flow=xtls-rprx-vision
            is_info_show+=(15)
            is_info_str+=("$is_flow")
        fi
        is_info_show+=(4 8 16 17 18)
        is_info_str+=("$is_net_type" reality "$is_servername" chrome "$is_public_key")
        is_url="$is_protocol://$uuid@$is_addr:$port?encryption=none&security=reality&flow=$is_flow&type=$is_net_type&sni=$is_servername&pbk=$is_public_key&fp=chrome#$share_name"
        if [[ ! $is_public_key && ! $is_dont_show_info ]]; then
            warn '配置中没有 REALITY 公钥，无法生成客户端链接。'
            is_url=
        fi
        ;;
    direct)
        is_can_change=(0 1 7 8)
        is_info_show=(0 1 2 13 14)
        is_info_str=("$is_protocol" "$is_addr" "$port" "$door_addr" "$door_port")
        ;;
    socks)
        is_can_change=(0 1 12 4)
        is_info_show=(0 1 2 19 10)
        is_info_str=("$is_protocol" "$is_addr" "$port" "$is_socks_user" "$is_socks_pass")
        is_url="socks://$(printf '%s' "$is_socks_user:$is_socks_pass" | base64 -w 0)@${is_addr}:${port}#$share_name"
        ;;
    esac
    local max_label_width=22 label_width pad
    for ((i = 0; i < ${#is_info_show[@]}; i++)); do
        label_width=$(_display_width "${info_list[${is_info_show[i]}]}")
        (( label_width <= max_label_width )) || max_label_width=$label_width
    done
    printf '\n%s\n  %s\n%s\n' "$separator" "$is_config_name" "$separator"
    for ((i = 0; i < ${#is_info_show[@]}; i++)); do
        label=${info_list[${is_info_show[i]}]}
        label_width=$(_display_width "$label")
        pad=$(( max_label_width - label_width + 1 ))
        printf '  %s%*s= \e[%sm%s\e[0m\n' "$label" "$pad" '' "$is_color" "${is_info_str[i]}"
    done
    if [[ $is_dont_show_info ]]; then
        printf '%s\n' "$separator"
        return 0
    fi
    if [[ $is_url && $is_addr ]]; then
        printf '\n  %s\n  \e[4;%sm%s\e[0m\n' "${info_list[12]}" "$is_color" "$is_url"
        [[ $is_insecure ]] && {
            warn "某些客户端如(V2rayN 等)导入URL需手动将: 跳过证书验证(allowInsecure) 设置为 true, 或打开: 允许不安全的连接"
        }
    fi
    [[ $is_core_stop && ! $is_config_saved ]] && warn "$is_core_name 当前处于停止状态."
    [[ $is_caddy_stop && $host ]] && warn "Caddy 当前处于停止状态."
    printf '%s\n' "$separator"
}

# update core, sh, caddy
update() {
    local is_update_name is_show_name is_run_ver is_update_repo latest_ver
    case $1 in
    1)
        is_update_name=core
        is_show_name=$is_core_name
        is_run_ver=v${is_core_ver##* }
        is_update_repo=$is_core_repo
        ;;
    2)
        is_update_name=sh
        is_show_name="$is_core_name 脚本"
        is_run_ver=$is_sh_ver
        is_update_repo=$is_sh_repo
        ;;
    3)
        is_update_name=caddy
        is_show_name="Caddy"
        is_run_ver=$is_caddy_ver
        is_update_repo=$is_caddy_repo
        ;;
    esac
    load download.sh && get_latest_version "$is_update_name" || return 1
    if [[ $is_run_ver == "$latest_ver" ]]; then
        msg "\n$is_show_name 已是最新版本。\n"
        return 0
    fi
    msg "\n发现 $is_show_name 新版本 $latest_ver。\n"
    download "$is_update_name" "$latest_ver" || return 1
    msg "已更新 $is_show_name 至 $latest_ver。"
    msg "https://github.com/$is_update_repo/releases/tag/$latest_ver"
    if [[ $is_update_name == sh ]]; then
        return 10
    fi
    manage restart "$is_update_name" &
}

_refresh_service_status() {
    local http_port https_port
    is_core_ver=
    if [[ -x $is_core_bin ]]; then
        is_core_ver=$("$is_core_bin" version | awk 'NR == 1 { print $3 }')
    fi
    if systemctl is-active --quiet "$is_core"; then
        is_core_status=$(_green '● 运行中')
        is_core_stop=
    else
        is_core_status=$(_red '● 已停止')
        is_core_stop=1
    fi
    is_caddy= is_caddy_stop= is_http_port=80 is_https_port=443 is_caddy_https_port=443
    if [[ -f $is_caddy_bin && -d $is_caddy_dir ]] && systemctl cat caddy.service &>/dev/null; then
        is_caddy=1
        is_caddy_ver=$("$is_caddy_bin" version | awk 'NR == 1 { print $1 }')
        if [[ -r $is_caddyfile ]]; then
            http_port=$(awk '$1 == "http_port" {print $2; exit}' "$is_caddyfile")
            https_port=$(awk '$1 == "https_port" {print $2; exit}' "$is_caddyfile")
            is_http_port=${http_port:-80}
            is_https_port=${https_port:-443}
            is_caddy_https_port=$is_https_port
        fi
        if systemctl is-active --quiet caddy; then
            is_caddy_status=$(_green '● 运行中')
        else
            is_caddy_status=$(_red '● 已停止')
            is_caddy_stop=1
        fi
    fi
    _list_deletable_configs
    is_node_count=${#is_deletable_configs[@]}
}

_manage_bg() {
    (
        [[ ! ${is_conf_lock_fd-} ]] || exec {is_conf_lock_fd}<&-
        manage "$@"
    ) &
}

with_conf_lock() (
    local lock_fd is_conf_lock_fd
    if ! { exec {lock_fd}<"$is_conf_dir"; } || ! flock -n "$lock_fd"; then
        err '无法锁定节点配置目录。若有其他操作正在修改配置，请完成后重试。'
        return 1
    fi
    is_conf_lock_fd=$lock_fd
    "$@"
)

is_main_menu() {
    local status bbr_color core_version version_width
    local border='====================================================' separator='----------------------------------------------------'
    if [[ -t 1 ]]; then printf '正在获取公网 IP...'; fi
    get_ip_dual || :
    if [[ -t 1 ]]; then printf '\r\033[K'; fi
    while :; do
        _refresh_service_status
        printf '\n%s\n  sing-box 管理脚本 %s          by %s\n%s\n\n' "$border" "$is_sh_ver" "$author" "$border"
        core_version=${is_core_ver:+v${is_core_ver#v}}
        version_width=10
        (( ${#core_version} <= version_width )) || version_width=${#core_version}
        if [[ $is_caddy ]] && (( ${#is_caddy_ver} > version_width )); then
            version_width=${#is_caddy_ver}
        fi
        printf '  %-9s: %-*s  %s（%d 个节点）\n' sing-box "$version_width" "$core_version" "$is_core_status" "$is_node_count"
        [[ ! $is_caddy ]] || printf '  %-9s: %-*s  %s\n' Caddy "$version_width" "$is_caddy_ver" "$is_caddy_status"
        printf '  %-9s: %s\n' IPv4 "${is_ipv4:-无}" IPv6 "${is_ipv6:-无}"
        _bbr_inspect
        case $is_bbr_status in
        ok) bbr_color=$green ;;
        unsupported) bbr_color=$red ;;
        *) bbr_color=$yellow ;;
        esac
        printf '  %-9s: %b%s%b\n' BBR "$bbr_color" "$is_bbr_summary" "$none"
        printf '\n%s\n  节点管理\n' "$separator"
        printf '   1) %s       2) %s\n   3) %s       4) %s\n' "${mainmenu[@]:0:4}"
        printf '\n  服务与维护\n   5) %s       6) %s           7) %s\n' "${mainmenu[@]:4:3}"
        printf '\n  工具与帮助\n   8) %s           9) %s          10) %s\n%s\n' "${mainmenu[@]:7:3}" "$separator"
        ask mainmenu || return 0
        trap ':' INT
        _main_menu_action "$REPLY"
        status=$?
        trap - INT
        (( status != 10 )) || return 0
    done
}

# Each operation starts with fresh node and port-selection state.
_main_menu_action() (
    case $1 in
    1)
        _bbr_pre_add_gate || return 0
        with_conf_lock add
        ;;
    2)
        with_conf_lock change
        ;;
    3)
        info
        ;;
    4)
        with_conf_lock del
        ;;
    5)
        ask list is_do_manage '启动 停止 重启' || return 0
        manage "$REPLY" && msg "\n已执行：$is_do_manage\n"
        ;;
    6)
        is_tmp_list=("更新$is_core_name" "更新脚本")
        [[ $is_caddy ]] && is_tmp_list+=("更新Caddy")
        ask list is_do_update null "\n请选择更新:\n" || return 0
        update "$REPLY"
        ;;
    7)
        uninstall
        ;;
    8)
        msg
        load help.sh && show_help
        ;;
    9)
        ask list is_do_other '启用/修复BBR 日志管理 测试运行 重装脚本 设置DNS' || return 0
        case $REPLY in
        1)
            _bbr_enable_and_repair
            ;;
        2)
            load log.sh && log_menu
            ;;
        3)
            get test-run
            ;;
        4)
            get reinstall
            ;;
        5)
            load dns.sh && dns_set
            ;;
        esac
        ;;
    10)
        load help.sh && about
        ;;
    esac
)
