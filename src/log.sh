#!/bin/bash

log_menu() {
    local log_level log_file
    ask list log_action "实时查看日志 设置日志级别 禁用日志 清空日志文件" \
        '\n请选择日志操作（回车、0 或 q 返回）：\n' || return 0
    case $REPLY in
    1)
        if [[ -f $is_log_dir/access.log ]]; then
            msg '按 Ctrl+C 结束实时查看。'
            tail -f "$is_log_dir/access.log"
        else
            warn "找不到 $is_log_dir/access.log，日志可能尚未生成或已禁用。"
        fi
        ;;
    2)
        ask list log_level 'trace debug info warn error fatal panic' '\n请选择日志级别：\n' || return 0
        with_conf_lock update_config_json --arg output "$is_log_dir/access.log" --arg level "$log_level" \
            '.log={output:$output,level:$level,timestamp:true}' || return 1
        _manage_bg restart
        msg "已更新日志级别为 $log_level。"
        ;;
    3)
        with_conf_lock update_config_json '.log={"disabled":true}' || return 1
        rm -f -- "$is_log_dir"/*.log
        local remove_status=$?
        _manage_bg restart
        (( remove_status == 0 )) || { err '日志已禁用，但无法清理全部日志文件。'; return 1; }
        msg '已禁用日志并清理日志文件。'
        ;;
    4)
        for log_file in "$is_log_dir"/*.log; do
            [[ -f $log_file && ! -L $log_file ]] || continue
            if ! : >"$log_file"; then
                err "无法清空 $log_file。"
                return 1
            fi
        done
        msg '已清空日志文件。'
        ;;
    esac
}
