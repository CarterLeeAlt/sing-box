#!/bin/bash

unset ip is_ipv4 is_ipv6 is_ip_probed_v4 is_ip_probed_v6 _is_dns_probed_v4 _is_dns_probed_v6 _is_dig_install_tried

_run_with_timeout() {
    local seconds=$1
    shift
    if command -v timeout >/dev/null 2>&1; then
        timeout -k 1 "$seconds" "$@"
    else
        "$@"
    fi
}

_pkg_run() {
    local action=$1
    shift
    local -a options=()
    case ${cmd##*/} in
    apt-get)
        options=(-o Acquire::http::Timeout=10 -o Acquire::https::Timeout=10 -o Acquire::Retries=1)
        DEBIAN_FRONTEND=noninteractive _run_with_timeout 60 "$cmd" "${options[@]}" "$action" -y "$@"
        ;;
    yum)
        options=(--setopt=timeout=10 --setopt=retries=2)
        _run_with_timeout 60 "$cmd" "${options[@]}" "$action" -y "$@"
        ;;
    *) return 1 ;;
    esac
}

ensure_ip_deps() {
    [[ $EUID == 0 && ${cmd-} ]] && command -v "$cmd" >/dev/null 2>&1 || return 0
    local dns_package item pkg bin
    local -a requested=("$@") missing=()
    case ${cmd##*/} in
    apt-get) dns_package=dnsutils ;;
    yum) dns_package=bind-utils ;;
    *) return 0 ;;
    esac
    (( ${#requested[@]} )) || requested=(curl)
    for item in "${requested[@]}"; do
        case $item in
        dig | dnsutils | bind-utils)
            bin=dig
            pkg=$dns_package
            ;;
        *)
            bin=$item
            pkg=$item
            ;;
        esac
        command -v "$bin" >/dev/null 2>&1 || missing+=("$pkg")
    done
    [[ ${#missing[@]} != 0 ]] || return 0
    printf '正在安装缺失组件: %s\n' "${missing[*]}" >&2
    if ! _pkg_run install "${missing[@]}" >&2; then
        if [[ ${cmd##*/} == apt-get ]]; then
            _pkg_run update >&2 || :
        else
            _pkg_run install epel-release >&2 || :
        fi
        if ! _pkg_run install "${missing[@]}" >&2; then
            if (( ${#missing[@]} > 1 )); then
                for pkg in "${missing[@]}"; do
                    bin=$pkg
                    [[ $pkg == "$dns_package" ]] && bin=dig
                    command -v "$bin" >/dev/null 2>&1 && continue
                    _pkg_run install "$pkg" >&2 ||
                        printf '警告: 组件 %s 安装失败，将使用现有工具继续。\n' "$pkg" >&2
                done
            else
                printf '警告: 组件 %s 安装失败，将使用现有工具继续。\n' "${missing[0]}" >&2
            fi
        fi
    fi
}

_has_default_route() {
    command -v ip >/dev/null 2>&1 || return 0
    local target1=1.1.1.1 target2=8.8.8.8
    if [[ $1 == 6 ]]; then
        target1=2606:4700:4700::1111
        target2=2001:4860:4860::8888
    fi
    ip "-$1" route get "$target1" >/dev/null 2>&1 ||
        ip "-$1" route get "$target2" >/dev/null 2>&1
}

_is_ipv4() {
    local octet
    local -a octets
    [[ $1 =~ ^(0|[1-9][0-9]{0,2})(\.(0|[1-9][0-9]{0,2})){3}$ ]] || return 1
    IFS=. read -r -a octets <<<"$1"
    for octet in "${octets[@]}"; do
        (( octet <= 255 )) || return 1
    done
}

is_valid_public_ipv4() {
    _is_ipv4 "$1" || return 1
    local first second third fourth
    IFS=. read -r first second third fourth <<<"$1"
    case $first.$second.$third in
    0.* | 10.* | 127.* | 169.254.* | 192.168.* | 192.0.2 | 192.88.99 | 198.51.100 | 203.0.113)
        return 1 ;;
    esac
    (( first < 224 &&
        !(first == 100 && second >= 64 && second <= 127) &&
        !(first == 172 && second >= 16 && second <= 31) &&
        !(first == 198 && (second == 18 || second == 19)) &&
        !(first == 192 && second == 0 && third == 0 && fourth != 9 && fourth != 10) ))
}

normalize_ipv6() {
    local address=${1,,} left right missing i
    local -a left_parts=() right_parts=() all_parts=()
    local hextets='^([0-9a-f]{1,4}:)*[0-9a-f]{1,4}$'
    [[ $address == *:* && $address != *:::* ]] || return 1
    if [[ $address == *.* ]]; then
        local ipv4_tail=${address##*:} a b c d
        _is_ipv4 "$ipv4_tail" || return 1
        IFS=. read -r a b c d <<<"$ipv4_tail"
        address=$(printf '%s:%04x:%04x' "${address%:*}" "$(( (a << 8) | b ))" "$(( (c << 8) | d ))")
    fi
    if [[ $address == *::* ]]; then
        left=${address%%::*}
        right=${address#*::}
        [[ $right != *::* ]] || return 1
        if [[ $left ]]; then
            [[ $left =~ $hextets ]] || return 1
            IFS=: read -r -a left_parts <<<"$left"
        fi
        if [[ $right ]]; then
            [[ $right =~ $hextets ]] || return 1
            IFS=: read -r -a right_parts <<<"$right"
        fi
        missing=$(( 8 - ${#left_parts[@]} - ${#right_parts[@]} ))
        (( missing >= 1 )) || return 1
        all_parts=("${left_parts[@]}")
        for ((i = 0; i < missing; i++)); do
            all_parts+=(0)
        done
        all_parts+=("${right_parts[@]}")
    else
        [[ $address =~ $hextets ]] || return 1
        IFS=: read -r -a all_parts <<<"$address"
        (( ${#all_parts[@]} == 8 )) || return 1
    fi
    printf '%04x:%04x:%04x:%04x:%04x:%04x:%04x:%04x\n' \
        "0x${all_parts[0]}" "0x${all_parts[1]}" "0x${all_parts[2]}" "0x${all_parts[3]}" \
        "0x${all_parts[4]}" "0x${all_parts[5]}" "0x${all_parts[6]}" "0x${all_parts[7]}"
}

is_valid_public_ipv6() {
    local norm
    norm=$(normalize_ipv6 "$1") || return 1
    local h1 h2 h3 h4 h5 h6 h7 h8
    IFS=: read -r h1 h2 h3 h4 h5 h6 h7 h8 <<<"$norm"
    # Public global unicast addresses are in 2000::/3 (2000..3fff).
    (( 16#$h1 >= 0x2000 && 16#$h1 <= 0x3fff )) || return 1
    case $h1 in
    2001)
        # Exclude 2001:db8::/32 (doc) and non-globally-reachable 2001:0000::/23 (0x0000..0x01ff)
        # except RFC 6890 globally reachable allocations inside 2001::/23.
        (( 16#$h2 != 0x0db8 )) || return 1
        if (( 16#$h2 <= 0x01ff )); then
            if [[ $norm == "2001:0001:0000:0000:0000:0000:0000:0001" ||
                  $norm == "2001:0001:0000:0000:0000:0000:0000:0002" ]]; then
                return 0
            fi
            (( 16#$h2 == 0x0003 ||
                (16#$h2 == 0x0004 && 16#$h3 == 0x0112) ||
                (16#$h2 >= 0x0020 && 16#$h2 <= 0x003f) )) || return 1
        fi
        ;;
    2002)
        # 6to4 (RFC 3056): embedded IPv4 in h2:h3 must be a valid public IPv4 address
        is_valid_public_ipv4 "$(( 16#$h2 >> 8 )).$(( 16#$h2 & 0xff )).$(( 16#$h3 >> 8 )).$(( 16#$h3 & 0xff ))" || return 1
        ;;
    3ffe)
        # Exclude 3ffe::/16 (deprecated 6bone, IANA RESERVED)
        return 1
        ;;
    3fff)
        # Exclude 3fff::/20 (documentation, RFC 9637)
        (( 16#$h2 >= 0x1000 )) || return 1
        ;;
    esac
    return 0
}

_trim_ip_response() {
    local text=$1
    text=${text#"${text%%[![:space:]]*}"}
    printf '%s' "${text%"${text##*[![:space:]]}"}"
}

_extract_ip_from_response() {
    local family=$1 spec=$2 response=$3 kind=${2%%:*} line candidate found_ip= has_trace_meta=0 ip_count=0
    case $kind in
    trace)
        [[ $response != *'<'* ]] || return 1
        while IFS= read -r line; do
            line=${line%$'\r'}
            [[ -z $line ]] && continue
            [[ $line =~ ^[A-Za-z0-9_]+= ]] || return 1
            case $line in
            fl=* | h=* | ts=* | uag=* | loc=*) has_trace_meta=1 ;;
            ip=*)
                ip_count=$((ip_count + 1))
                found_ip=$(_trim_ip_response "${line#ip=}")
                ;;
            esac
        done <<<"$response"
        (( has_trace_meta && ip_count == 1 )) && [[ $found_ip ]] || return 1
        "is_valid_public_ipv$family" "$found_ip" || return 1
        printf '%s\n' "$found_ip"
        ;;
    text)
        candidate=$(_trim_ip_response "$response")
        [[ $candidate != *$'\n'* ]] || return 1
        "is_valid_public_ipv$family" "$candidate" || return 1
        printf '%s\n' "$candidate"
        ;;
    json | json-data)
        command -v jq >/dev/null 2>&1 || return 1
        local field_expr='.ip? // empty' ret_check='.'
        if [[ $kind == json-data ]]; then
            field_expr='.data.ip? // empty'
            ret_check='select((has("ret") | not) or (.ret == "ok"))'
        fi
        candidate=$(jq -ser "
            select(length == 1) | .[0]
            | select(type == \"object\")
            | select((has(\"error\") | not) or (.error == false) or (.error == null))
            | select((has(\"success\") | not) or (.success == true))
            | $ret_check
            | ($field_expr)
            | select(type == \"string\" and (explode | all(. >= 32 and . != 127)))
        " <<<"$response" 2>/dev/null) || return 1
        candidate=$(_trim_ip_response "$candidate")
        "is_valid_public_ipv$family" "$candidate" || return 1
        printf '%s\n' "$candidate"
        ;;
    *) return 1 ;;
    esac
}

_extract_ip_from_dns() {
    local family=$1 _spec=$2 response=$3 line
    while IFS= read -r line; do
        line=$(_trim_ip_response "$line")
        if [[ $line == \"*\" ]]; then
            line=${line:1:-1}
        fi
        if "is_valid_public_ipv$family" "$line"; then
            printf '%s\n' "$line"
            return 0
        fi
    done <<<"$response"
    return 1
}

# Executed directly inside a background subshell; exec ensures $! is the real network process.
_exec_ip_http_fetch() {
    local family=$1 url=${2#*:}
    if command -v curl >/dev/null 2>&1; then
        exec curl -g -fsSL "-$family" --noproxy '*' --connect-timeout 2 --max-time 2.5 -A 'sing-box-script/1.0' "$url"
    fi
    if command -v timeout >/dev/null 2>&1; then
        exec timeout -k 1 3 wget "-$family" -qO- --no-proxy --dns-timeout=2 --connect-timeout=2 --read-timeout=2 --tries=1 "$url"
    fi
    exec wget "-$family" -qO- --no-proxy --dns-timeout=2 --connect-timeout=2 --read-timeout=2 --tries=1 "$url"
}

_exec_ip_dns_fetch() {
    local family=$1 source=$2
    local -a query
    case $source in
    opendns)
        query=(myip.opendns.com "@resolver1.opendns.com")
        [[ $family == 6 ]] && query+=(AAAA)
        ;;
    cloudflare)
        query=(ch txt whoami.cloudflare @1.1.1.1)
        [[ $family == 6 ]] && query[3]=@2606:4700:4700::1111
        ;;
    akamai) query=(whoami.akamai.net @ns1-1.akamaitech.net) ;;
    esac
    if command -v timeout >/dev/null 2>&1; then
        exec timeout -k 1 2 dig "-$family" +short +time=2 +tries=1 "${query[@]}"
    fi
    exec dig "-$family" +short +time=2 +tries=1 "${query[@]}"
}

_race_ip_sources() (
    local family=$1 deadline=$2 fetch=$3 extract=$4
    shift 4
    local directory timer spec index line candidate timed_out=0
    local -a workers=() pending_idx=() remaining=()
    directory=$(mktemp -d) || return 1
    _cleanup_race() {
        [[ ${timer-} ]] && kill "$timer" 2>/dev/null
        (( ${#workers[@]} )) && kill "${workers[@]}" 2>/dev/null
        wait ${timer:+"$timer"} "${workers[@]}" 2>/dev/null
        rm -rf -- "$directory"
    }
    trap _cleanup_race EXIT
    trap 'exit 1' INT TERM
    (
        prev_bg=${!-}
        sleeper=
        trap 'target=${sleeper:-}; [[ ! $target && ${!-} && ${!-} != "$prev_bg" ]] && target=$!; [[ $target ]] && kill "$target" 2>/dev/null; [[ $target ]] && wait "$target" 2>/dev/null; exit 143' TERM INT
        sleep "$deadline" &
        sleeper=$!
        wait "$sleeper" 2>/dev/null && : >"$directory/timeout.flag"
    ) &
    timer=$!
    for spec in "$@"; do
        index=${#workers[@]}
        pending_idx+=("$index")
        (
            prev_bg=${!-}
            child=
            trap 'target=${child:-}; [[ ! $target && ${!-} && ${!-} != "$prev_bg" ]] && target=$!; [[ $target ]] && kill "$target" 2>/dev/null; [[ $target ]] && wait "$target" 2>/dev/null; exit 143' TERM INT
            "$fetch" "$family" "$spec" >"$directory/$index.out" 2>/dev/null &
            child=$!
            if wait "$child" 2>/dev/null && [[ -s $directory/$index.out ]] &&
                [[ $(tr -dc '\0' <"$directory/$index.out" | wc -c) -eq 0 ]]; then
                "$extract" "$family" "$spec" "$(<"$directory/$index.out")" >"$directory/$index.ext" 2>/dev/null &
                child=$!
                if wait "$child" 2>/dev/null && [[ -s $directory/$index.ext ]]; then
                    printf 'OK:%s\n' "$(<"$directory/$index.ext")" >"$directory/$index.tmp"
                else
                    printf 'FAIL\n' >"$directory/$index.tmp"
                fi
            else
                printf 'FAIL\n' >"$directory/$index.tmp"
            fi
            mv -f -- "$directory/$index.tmp" "$directory/$index.res"
        ) &
        workers[index]=$!
    done
    while (( ${#pending_idx[@]} )); do
        [[ -f $directory/timeout.flag ]] && timed_out=1
        remaining=()
        for index in "${pending_idx[@]}"; do
            if [[ -f $directory/$index.res ]]; then
                line=$(<"$directory/$index.res")
                if [[ $line == OK:* ]]; then
                    candidate=${line#OK:}
                    if [[ $candidate ]]; then
                        printf '%s\n' "$candidate"
                        return 0
                    fi
                fi
                continue
            fi
            remaining+=("$index")
        done
        pending_idx=("${remaining[@]}")
        (( ${#pending_idx[@]} )) || break
        (( timed_out )) && break
        sleep 0.05
    done
    return 1
)

_probe_ip_batch() {
    local family=$1 deadline=$2
    shift 2
    _race_ip_sources "$family" "$deadline" _exec_ip_http_fetch _extract_ip_from_response "$@"
}

_probe_ip_dns() {
    _has_default_route "$1" || return 1
    command -v dig >/dev/null 2>&1 || return 1
    local -a sources=(opendns cloudflare)
    [[ $1 == 4 ]] && sources+=(akamai)
    _race_ip_sources "$1" 2 _exec_ip_dns_fetch _extract_ip_from_dns "${sources[@]}"
}

_probe_public_ip_http() {
    _has_default_route "$1" || return 1
    if [[ $1 == 4 ]]; then
        _probe_ip_batch 4 2.5 \
            'trace:https://1.1.1.1/cdn-cgi/trace' \
            'text:https://api4.ipify.org' \
            'text:https://ipv4.icanhazip.com' \
            'text:https://checkip.amazonaws.com' ||
        _probe_ip_batch 4 2.5 \
            'text:https://v4.ident.me' \
            'text:https://ifconfig.me/ip' \
            'text:https://ipinfo.io/ip' \
            'json-data:https://myip.ipip.net/json' ||
        _probe_ip_batch 4 2.5 \
            'trace:https://cloudflare.com/cdn-cgi/trace' \
            'json:https://api.ipapi.is' \
            'json:https://api-ipv4.ip.sb/geoip' \
            'json:https://ifconfig.co/json' \
            'json:https://ipapi.co/json' \
            'trace:https://one.one.one.one/cdn-cgi/trace'
    else
        _probe_ip_batch 6 2 \
            'trace:https://[2606:4700:4700::1111]/cdn-cgi/trace' \
            'text:https://api6.ipify.org' \
            'text:https://ipv6.icanhazip.com' \
            'text:https://v6.ident.me' ||
        _probe_ip_batch 6 2 \
            'text:https://api-ipv6.ip.sb/ip' \
            'text:https://ifconfig.me/ip' \
            'text:https://ifconfig.co/ip'
    fi
}

_ensure_http_client_if_none() {
    command -v curl >/dev/null 2>&1 || command -v wget >/dev/null 2>&1 || ensure_ip_deps curl
}

_set_cached_ip() {
    local family=$1 value=$2
    if [[ $family == 4 ]]; then
        is_ipv4=$value
        is_ip_probed_v4=1
    else
        is_ipv6=$value
        is_ip_probed_v6=1
    fi
}

_try_dns_fallback_once() {
    local force=${1-} mode=${2:-dual} val= need_v4=0 need_v6=0
    if [[ $force == force ]]; then
        _is_dig_install_tried=
        _is_dns_probed_v4=
        _is_dns_probed_v6=
    fi
    # Unify fallback policy across menu (dual) and direct commands (single):
    # only fall back to DNS when HTTP failed to obtain any public IP.
    if [[ $mode == dual || $mode == single ]]; then
        [[ ${is_ipv4-} || ${is_ipv6-} ]] && return 0
        [[ ! ${_is_dns_probed_v4-} ]] && _has_default_route 4 && need_v4=1
        [[ ! ${_is_dns_probed_v6-} ]] && _has_default_route 6 && need_v6=1
    elif [[ $mode == v4 ]]; then
        [[ ${is_ipv4-} || ${_is_dns_probed_v4-} ]] && return 0
        _has_default_route 4 && need_v4=1
    elif [[ $mode == v6 ]]; then
        [[ ${is_ipv6-} || ${_is_dns_probed_v6-} ]] && return 0
        _has_default_route 6 && need_v6=1
    fi
    (( need_v4 || need_v6 )) || return 0
    if [[ ! ${_is_dig_install_tried-} ]] && ! command -v dig >/dev/null 2>&1; then
        _is_dig_install_tried=1
        ensure_ip_deps dig
    fi
    if ! command -v dig >/dev/null 2>&1; then
        (( need_v4 )) && _is_dns_probed_v4=1
        (( need_v6 )) && _is_dns_probed_v6=1
        return 0
    fi
    if [[ $mode == dual ]] && (( need_v4 && need_v6 )); then
        local dns_dir pid_d4 pid_d6 val_d4 val_d6
        if dns_dir=$(mktemp -d); then
            _is_dns_probed_v4=1
            _is_dns_probed_v6=1
            _probe_ip_dns 4 >"$dns_dir/ipv4" &
            pid_d4=$!
            _probe_ip_dns 6 >"$dns_dir/ipv6" &
            pid_d6=$!
            if wait "$pid_d4"; then val_d4=$(<"$dns_dir/ipv4"); else val_d4=; fi
            if wait "$pid_d6"; then val_d6=$(<"$dns_dir/ipv6"); else val_d6=; fi
            rm -f -- "$dns_dir/ipv4" "$dns_dir/ipv6"
            rmdir -- "$dns_dir"
            [[ $val_d4 ]] && _set_cached_ip 4 "$val_d4"
            [[ $val_d6 ]] && _set_cached_ip 6 "$val_d6"
            return 0
        fi
    fi
    if (( need_v4 )); then
        _is_dns_probed_v4=1
        if val=$(_probe_ip_dns 4); then
            _set_cached_ip 4 "$val"
        fi
    fi
    if (( need_v6 )) && [[ $mode != single || ! ${is_ipv4-} ]]; then
        _is_dns_probed_v6=1
        if val=$(_probe_ip_dns 6); then
            _set_cached_ip 6 "$val"
        fi
    fi
}

_probe_family_http_cached() {
    local family=$1 force=${2-}
    local probed_var=is_ip_probed_v$family val_var=is_ipv$family result=
    if [[ ! ${!probed_var-} || $force == force ]]; then
        _ensure_http_client_if_none
        result=$(_probe_public_ip_http "$family") || result=
        _set_cached_ip "$family" "$result"
    fi
    [[ ${!val_var-} ]]
}

get_ip_v4() {
    _probe_family_http_cached 4 "${1-}" || _try_dns_fallback_once "${1-}" v4
    [[ ${is_ipv4-} ]]
}

get_ip_v6() {
    _probe_family_http_cached 6 "${1-}" || _try_dns_fallback_once "${1-}" v6
    [[ ${is_ipv6-} ]]
}

get_ip_dual() {
    local directory pid_v4 pid_v6 val_v4 val_v6
    if [[ ! ${is_ip_probed_v4-} || ! ${is_ip_probed_v6-} || ${1-} == force ]]; then
        _ensure_http_client_if_none
        if ! directory=$(mktemp -d); then
            export ip=
            return 1
        fi
        if [[ ! ${is_ip_probed_v4-} || ${1-} == force ]]; then
            _probe_public_ip_http 4 >"$directory/ipv4" &
            pid_v4=$!
        fi
        if [[ ! ${is_ip_probed_v6-} || ${1-} == force ]]; then
            _probe_public_ip_http 6 >"$directory/ipv6" &
            pid_v6=$!
        fi
        if [[ ${pid_v4-} ]]; then
            if wait "$pid_v4"; then val_v4=$(<"$directory/ipv4"); else val_v4=; fi
            _set_cached_ip 4 "$val_v4"
        fi
        if [[ ${pid_v6-} ]]; then
            if wait "$pid_v6"; then val_v6=$(<"$directory/ipv6"); else val_v6=; fi
            _set_cached_ip 6 "$val_v6"
        fi
        rm -f -- "$directory/ipv4" "$directory/ipv6"
        rmdir -- "$directory"
        _try_dns_fallback_once "${1-}" dual
    fi
    ip=${is_ipv4:-${is_ipv6-}}
    export ip is_ipv4 is_ipv6
    [[ $ip ]]
}

get_ip() {
    local force=${1-}
    if [[ $force != force ]]; then
        [[ ${is_no_auto_tls-} || ${is_gen-} || ${is_dont_get_ip-} ]] && return 0
        if [[ ${is_ip_probed_v4-} || ${is_ip_probed_v6-} ]] &&
            ( is_valid_public_ipv4 "${ip-}" || is_valid_public_ipv6 "${ip-}" ); then
            return 0
        fi
    fi
    if _probe_family_http_cached 4 "$force"; then
        ip=$is_ipv4
        [[ $force == force ]] && unset is_ip_probed_v6 is_ipv6
    elif _probe_family_http_cached 6 "$force"; then
        ip=$is_ipv6
    else
        _try_dns_fallback_once "$force" single
        ip=${is_ipv4:-${is_ipv6-}}
    fi
    export ip
    [[ $ip ]]
}
