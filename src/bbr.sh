#!/bin/bash

BBR_PROC_ROOT=${BBR_PROC_ROOT:-/proc}
BBR_SYSCTL_CONF=${BBR_SYSCTL_CONF:-/etc/sysctl.conf}
BBR_SYSCTL_DIR=${BBR_SYSCTL_DIR:-/etc/sysctl.d}
BBR_SYSCTL_FILE=${BBR_SYSCTL_FILE:-$BBR_SYSCTL_DIR/99-bbr.conf}

_bbr_config_paths() (
    local -a paths
    shopt -s nullglob dotglob
    paths=("$BBR_SYSCTL_DIR"/*.conf)
    if (( ${#paths[@]} )); then
        printf '%s\0' "${paths[@]}" | LC_ALL=C sort -z
    fi
    if [[ ${BBR_SYSCTL_FILE%/*} != "$BBR_SYSCTL_DIR" || $BBR_SYSCTL_FILE != *.conf ]]; then
        printf '%s\0' "$BBR_SYSCTL_FILE"
    fi
    printf '%s\0' "$BBR_SYSCTL_CONF"
)

# Inspect and remove assignments with the same parser.
_bbr_config_lines() {
    awk -v mode="$1" '
        function trim(text) {
            sub(/^[[:space:]]+/, "", text)
            sub(/[[:space:]]+$/, "", text)
            return text
        }
        {
            line = trim($0)
            equals = index(line, "=")
            if (equals && line !~ /^[#;]/) {
                sub(/^-[[:space:]]*/, "", line)
                equals = index(line, "=")
                key = trim(substr(line, 1, equals - 1))
                gsub(/\//, ".", key)
                if (key == "net.core.default_qdisc" || key == "net.ipv4.tcp_congestion_control") {
                    if (mode == "inspect")
                        printf "%s\t%d\t%s\n", key, NR, trim(substr(line, equals + 1))
                    next
                }
            }
            if (mode == "clean") print
        }
    ' "$2"
}

_bbr_proc_writable() {
    local path=$1 mount options matched_path longest=0 read_only=0
    [[ -w $path ]] || return 1
    if [[ -r $BBR_PROC_ROOT/mounts ]]; then
        while read -r _ mount _ options _; do
            matched_path=$path
            [[ $mount != /proc && $mount != /proc/* ]] || matched_path=/proc${path#"$BBR_PROC_ROOT"}
            if [[ $matched_path == "$mount" || $matched_path == "${mount%/}/"* ]] && (( ${#mount} >= longest )); then
                longest=${#mount}
                read_only=0
                [[ ,$options, == *,ro,* ]] && read_only=1
            fi
        done <"$BBR_PROC_ROOT/mounts"
    fi
    (( !read_only ))
}

_bbr_has_available_cc() {
    [[ " $is_bbr_avail_cc " == *' bbr '* ]]
}

_bbr_managed_target() {
    local path=$BBR_SYSCTL_FILE target
    if [[ -L $path && ! -e $path ]]; then
        printf 'BBR 配置 %s 是断开的符号链接。\n' "$path" >&2
        return 1
    fi
    if ! target=$(readlink -f -- "$path"); then
        # A new file can also need its parent directory created.
        if [[ -e $path || -L $path ]] || ! target=$(readlink -m -- "$path"); then
            printf '无法解析 BBR 配置路径 %s。\n' "$path" >&2
            return 1
        fi
    fi
    if [[ $target == /dev/null ]]; then
        printf 'BBR 配置 %s 被屏蔽（指向 /dev/null）。\n' "$path" >&2
    elif [[ -e $target && ! -f $target ]]; then
        printf 'BBR 配置目标 %s 不是普通文件。\n' "$target" >&2
    elif [[ -e $target && ( ! -r $target || ! -w $target ) ]]; then
        printf 'BBR 配置目标 %s 不可读或不可写。\n' "$target" >&2
    else
        printf '%s\n' "$target"
        return 0
    fi
    return 1
}

_bbr_inspect() {
    local LC_ALL=C cc_file=$BBR_PROC_ROOT/sys/net/ipv4/tcp_congestion_control
    local path path_after target managed entries key line value expected qdisc_count=0 cc_count=0
    local have_qdisc=0 have_cc=0
    local -a issues=() paths=() qdisc_positions=() cc_positions=()
    local -A seen=() later_paths=()
    is_bbr_curr_cc= is_bbr_curr_qdisc= is_bbr_avail_cc=
    [[ ! -r $cc_file ]] || read -r is_bbr_curr_cc <"$cc_file"
    [[ ! -r $BBR_PROC_ROOT/sys/net/core/default_qdisc ]] ||
        read -r is_bbr_curr_qdisc <"$BBR_PROC_ROOT/sys/net/core/default_qdisc"
    [[ ! -r $BBR_PROC_ROOT/sys/net/ipv4/tcp_available_congestion_control ]] ||
        read -r is_bbr_avail_cc <"$BBR_PROC_ROOT/sys/net/ipv4/tcp_available_congestion_control"

    is_bbr_edit_files=()
    is_bbr_scan_errors=()
    is_bbr_conflicts=()
    is_bbr_duplicates=()
    is_bbr_overrides=()
    is_bbr_detail=
    if ! is_bbr_managed_file=$(_bbr_managed_target 2>&1); then
        is_bbr_scan_errors+=("$is_bbr_managed_file")
        is_bbr_managed_file=
    fi
    managed=$is_bbr_managed_file
    while IFS= read -r -d '' path; do
        [[ $managed || $path != "$BBR_SYSCTL_FILE" ]] || continue
        [[ -e $path || -L $path ]] || continue
        [[ ! -d $path ]] || continue
        if ! target=$(readlink -f -- "$path"); then
            is_bbr_scan_errors+=("无法解析路径 $path")
            continue
        fi
        [[ $target != /dev/null ]] || continue
        if [[ ! -f $target || ! -r $target ]]; then
            is_bbr_scan_errors+=("无法读取 $path")
            continue
        fi
        # Keep each load position for overrides, and count each real file once.
        if [[ $target != "$managed" ]] &&
            { [[ $path == "$BBR_SYSCTL_CONF" ]] || [[ ${path##*/} > ${BBR_SYSCTL_FILE##*/} ]]; }; then
            later_paths[$target]+="${later_paths[$target]:+$'\n'}$path"
        fi
        [[ ! ${seen[$target]+yes} ]] || continue
        seen[$target]=1
        paths+=("$path")
    done < <(_bbr_config_paths)

    for path in "${paths[@]}"; do
        if ! target=$(readlink -f -- "$path") || ! entries=$(_bbr_config_lines inspect "$target"); then
            is_bbr_scan_errors+=("无法扫描 $path")
            continue
        fi
        [[ $entries ]] || continue
        if [[ $target != "$managed" ]]; then
            is_bbr_edit_files+=("$target")
        fi
        if [[ ${later_paths[$target]} ]]; then
            while IFS= read -r path_after; do
                is_bbr_overrides+=("$path_after（加载晚于 $BBR_SYSCTL_FILE）")
            done <<<"${later_paths[$target]}"
        fi
        while IFS=$'\t' read -r key line value; do
            if [[ $key == net.core.default_qdisc ]]; then
                expected=fq
                (( ++qdisc_count ))
                qdisc_positions+=("$path:$line")
                [[ $target != "$managed" || $value != "$expected" ]] || have_qdisc=1
            else
                expected=bbr
                (( ++cc_count ))
                cc_positions+=("$path:$line")
                [[ $target != "$managed" || $value != "$expected" ]] || have_cc=1
            fi
            if [[ $value != "$expected" ]]; then
                is_bbr_conflicts+=("$path:$line $key = ${value:-<空>}（应为 $expected）")
            fi
        done <<<"$entries"
    done
    (( qdisc_count <= 1 )) || is_bbr_duplicates+=("net.core.default_qdisc: ${qdisc_positions[*]}")
    (( cc_count <= 1 )) || is_bbr_duplicates+=("net.ipv4.tcp_congestion_control: ${cc_positions[*]}")
    [[ ${is_bbr_curr_qdisc} == fq ]] || issues+=("当前队列为 ${is_bbr_curr_qdisc:-不可读}（应为 fq）")
    if [[ ! -f $BBR_SYSCTL_FILE ]] || (( !have_qdisc || !have_cc )); then
        issues+=("$BBR_SYSCTL_FILE 缺少完整的 fq / bbr 持久化配置")
    fi
    for entries in "${is_bbr_conflicts[@]}"; do issues+=("冲突: $entries"); done
    for entries in "${is_bbr_duplicates[@]}"; do issues+=("重复: $entries"); done
    for entries in "${is_bbr_overrides[@]}"; do issues+=("更晚覆盖: $entries"); done
    issues+=("${is_bbr_scan_errors[@]}")

    if [[ $is_bbr_curr_cc == bbr ]]; then
        if (( ${#issues[@]} == 0 )); then
            is_bbr_status=ok
            is_bbr_summary="已开启 (bbr / fq)"
            is_bbr_detail=$is_bbr_summary
            return 0
        fi
        if [[ $is_bbr_curr_qdisc == fq ]] && ! _bbr_proc_writable "$cc_file"; then
            is_bbr_status=ok
            is_bbr_summary="已开启 (bbr / fq，由宿主机托管)"
            is_bbr_detail=$is_bbr_summary
            return 0
        fi
        if [[ $is_bbr_curr_qdisc != fq ]] &&
            { ! _bbr_proc_writable "$cc_file" || ! _bbr_proc_writable "$BBR_PROC_ROOT/sys/net/core/default_qdisc"; }; then
            is_bbr_status=unsupported
            is_bbr_summary="不支持修复（当前 bbr / ${is_bbr_curr_qdisc:-不可读}，/proc/sys 只读）"
        else
            is_bbr_status=needs_repair
            is_bbr_summary="需修复 (${issues[0]})"
        fi
    elif [[ ! -e $cc_file ]]; then
        is_bbr_status=unsupported
        is_bbr_summary="不支持（缺少 $cc_file）"
    elif ! _bbr_proc_writable "$cc_file"; then
        is_bbr_status=unsupported
        is_bbr_summary="不支持（$cc_file 只读或不可写）"
    elif ! _bbr_has_available_cc && ! modinfo tcp_bbr >/dev/null 2>&1; then
        is_bbr_status=unsupported
        is_bbr_summary="不支持（可用算法中没有 bbr，且 modinfo 找不到 tcp_bbr 模块）"
    else
        is_bbr_status=off
        is_bbr_summary="未开启（当前算法 ${is_bbr_curr_cc:-不可读}）"
    fi
    local detail_heading=$is_bbr_summary
    if [[ $is_bbr_status == needs_repair ]]; then
        detail_heading=需修复
    elif [[ $is_bbr_status == unsupported && $is_bbr_curr_cc == bbr ]]; then
        detail_heading='不支持修复（/proc/sys 只读或不可写）'
    fi
    printf -v is_bbr_detail '%s\n' "$detail_heading" "${issues[@]}"
    is_bbr_detail=${is_bbr_detail%$'\n'}
}

_bbr_write_config() {
    local target=$1 mode=$2 temporary
    temporary=$(mktemp -- "${target}.XXXXXX") || return 1
    if {
        if [[ $mode == clean || -e $target ]]; then
            _bbr_config_lines clean "$target"
        fi && if [[ $mode == managed ]]; then
            printf 'net.core.default_qdisc = fq\nnet.ipv4.tcp_congestion_control = bbr\n'
        fi
    } >"$temporary" && {
        if [[ -e $target ]]; then
            chown --reference="$target" -- "$temporary" && chmod --reference="$target" -- "$temporary"
        else
            chmod 0644 -- "$temporary"
        fi
    } && mv -fT -- "$temporary" "$target"; then
        return 0
    fi
    rm -f -- "$temporary"
    return 1
}

_bbr_restore_config() {
    local backup=$1 target=$2 temporary
    temporary=$(mktemp -- "${target}.XXXXXX") || return 1
    if cp -p -- "$backup" "$temporary" && mv -fT -- "$temporary" "$target"; then
        return 0
    fi
    rm -f -- "$temporary"
    return 1
}

_bbr_rollback() {
    local backup_dir=$1 count=$2 index target failed=0
    shift 2
    local -a targets=("$@")
    for ((index = count - 1; index >= 0; --index)); do
        target=${targets[index]}
        if [[ -e $backup_dir/$index ]]; then
            if ! _bbr_restore_config "$backup_dir/$index" "$target"; then
                printf '无法恢复 %s，备份已保留在 %s。\n' "$target" "$backup_dir/$index" >&2
                failed=1
            fi
        elif ! rm -f -- "$target"; then
            printf '无法清理新建的 BBR 配置 %s，备份目录已保留在 %s。\n' "$target" "$backup_dir" >&2
            failed=1
        fi
    done
    (( !failed )) || return 1
    rm -rf -- "$backup_dir"
}

_bbr_enable_and_repair() {
    local output target managed qdisc_file=$BBR_PROC_ROOT/sys/net/core/default_qdisc
    local backup_dir index mode apply_ok=0 verification_detail quiet=0 module_error= system_error=
    local -a targets
    [[ ${1-} != --quiet ]] || quiet=1
    _bbr_inspect
    managed=$is_bbr_managed_file
    if [[ ! $managed ]]; then
        printf '%s\n' "${is_bbr_scan_errors[@]}" >&2
        return 1
    fi
    if [[ $is_bbr_status == ok ]]; then
        printf 'BBR %s，无需修改。\n' "$is_bbr_summary"
        return 0
    fi
    if (( !quiet )); then
        printf 'BBR %s\n' "$is_bbr_detail"
    fi
    if [[ $is_bbr_status == unsupported ]]; then
        (( !quiet )) || printf 'BBR %s\n' "$is_bbr_detail" >&2
        return 2
    fi
    if ! command -v sysctl >/dev/null; then
        (( !quiet )) || printf 'BBR %s\n' "$is_bbr_detail" >&2
        printf '缺少 sysctl 命令（请安装 procps）\n' >&2
        return 1
    fi
    if (( ${#is_bbr_scan_errors[@]} )); then
        (( !quiet )) || printf 'BBR %s\n' "$is_bbr_detail" >&2
        return 1
    fi
    if ! _bbr_has_available_cc; then
        if ! output=$(modprobe tcp_bbr 2>&1); then
            module_error="加载 tcp_bbr 失败: $output"
            (( quiet )) || printf '%s\n' "$module_error" >&2
        fi
        is_bbr_avail_cc=
        if [[ -r $BBR_PROC_ROOT/sys/net/ipv4/tcp_available_congestion_control ]]; then
            read -r is_bbr_avail_cc <"$BBR_PROC_ROOT/sys/net/ipv4/tcp_available_congestion_control"
        fi
        if ! _bbr_has_available_cc; then
            [[ ! $module_error || $quiet == 0 ]] || printf '%s\n' "$module_error" >&2
            printf '加载后仍未发现 bbr，可用算法: %s\n' "${is_bbr_avail_cc:-不可读}" >&2
            return 2
        fi
    fi
    if ! _bbr_proc_writable "$qdisc_file" || ! _bbr_proc_writable "$BBR_PROC_ROOT/sys/net/ipv4/tcp_congestion_control"; then
        printf '无法应用 BBR，拥塞控制或队列的 /proc/sys 设置只读、不可写或不存在。\n' >&2
        return 1
    fi

    if ! mkdir -p -- "$BBR_SYSCTL_DIR" || [[ -e $managed && ! -f $managed ]]; then
        printf '无法写入 BBR 持久化配置 %s\n' "$BBR_SYSCTL_FILE" >&2
        return 1
    fi
    if ! backup_dir=$(mktemp -d); then
        printf '无法创建 BBR 配置备份目录。\n' >&2
        return 1
    fi
    targets=("${is_bbr_edit_files[@]}" "$managed")
    for index in "${!targets[@]}"; do
        target=${targets[index]}
        [[ $target != "$managed" || -e $target ]] || continue
        if ! cp -p -- "$target" "$backup_dir/$index"; then
            printf '无法备份 %s。\n' "$target" >&2
            rm -rf -- "$backup_dir"
            return 1
        fi
    done

    for index in "${!targets[@]}"; do
        target=${targets[index]}
        mode=clean
        [[ $target != "$managed" ]] || mode=managed
        _bbr_write_config "$target" "$mode" && continue

        if [[ $mode == managed ]]; then
            printf '无法写入 BBR 持久化配置 %s\n' "$BBR_SYSCTL_FILE" >&2
        else
            printf '无法清理 %s 中的 BBR 设置。\n' "$target" >&2
        fi
        # Include a failed creation so rollback can remove any residue.
        if [[ $mode == managed && ! -e $backup_dir/$index ]]; then
            (( ++index ))
        fi
        _bbr_rollback "$backup_dir" "$index" "${targets[@]}" || :
        return 1
    done

    if output=$(sysctl --system 2>&1); then
        apply_ok=1
    else
        system_error=$output
        (( quiet )) || printf 'sysctl --system 执行失败，尝试单独加载 %s：\n%s\n' "$BBR_SYSCTL_FILE" "$system_error" >&2
        if output=$(sysctl -p "$BBR_SYSCTL_FILE" 2>&1); then
            apply_ok=1
            if (( quiet )); then
                printf 'sysctl --system 执行失败（已单独加载 %s）：\n%s\n' "$BBR_SYSCTL_FILE" "$system_error" >&2
            else
                printf '其他 sysctl 配置加载报错，%s 已单独加载。\n' "$BBR_SYSCTL_FILE"
            fi
        else
            (( !quiet )) || printf 'sysctl --system 执行失败：\n%s\n' "$system_error" >&2
            printf '单独加载 BBR 配置失败：\n%s\n' "$output" >&2
        fi
    fi
    _bbr_inspect
    if (( apply_ok )) && [[ $is_bbr_status == ok ]]; then
        rm -rf -- "$backup_dir"
        printf 'BBR %s，已核验运行和持久化配置。\n' "$is_bbr_summary"
        return 0
    fi
    verification_detail=$is_bbr_detail
    _bbr_rollback "$backup_dir" "${#targets[@]}" "${targets[@]}" || :
    _bbr_inspect
    if (( apply_ok )); then
        printf 'BBR 配置加载后的复核未通过：\n%s\n' "$verification_detail" >&2
    fi
    printf 'BBR 开启/修复未成功。当前算法 %s，队列 %s。\n%s\n' \
        "${is_bbr_curr_cc:-不可读}" "${is_bbr_curr_qdisc:-不可读}" "$is_bbr_detail" >&2
    return 1
}

_bbr_ensure_on_install() {
    local bbr_diag=
    _bbr_inspect
    is_bbr_install_result=0
    is_bbr_install_diag=
    if [[ $is_bbr_status == ok ]]; then
        printf 'BBR %s。\n' "$is_bbr_summary"
    else
        bbr_diag=$(_bbr_enable_and_repair --quiet 2>&1) || {
            is_bbr_install_result=$?
            is_bbr_install_diag=$bbr_diag
        }
        _bbr_inspect
        [[ ! $bbr_diag ]] || printf '%s\n' "$bbr_diag"
    fi
    return 0
}

_bbr_pre_add_gate() {
    local answer
    _bbr_inspect
    case $is_bbr_status in
    ok) return 0 ;;
    unsupported)
        warn "$is_bbr_detail"
        printf '当前环境无法开启 BBR，是否仍继续新建节点? [y/N]: '
        IFS= read -r answer && [[ $answer == [yY] ]]
        return
        ;;
    esac
    printf 'BBR %s\n' "$is_bbr_detail"
    while :; do
        printf '强烈建议先开启/修复 BBR 优化网络性能，是否立即开启/修复? [Y/n]: '
        IFS= read -r answer || return 1
        case $answer in
        '' | [yY])
            _bbr_enable_and_repair && return 0
            printf 'BBR 开启/修复未成功，是否仍继续新建节点? [y/N]: '
            IFS= read -r answer && [[ $answer == [yY] ]]
            return
            ;;
        [nN])
            warn "跳过开启 BBR 可能导致跨境/高丢包链路性能明显下降。"
            return 0
            ;;
        *) printf '请输入 y 或 n。\n' ;;
        esac
    done
}
