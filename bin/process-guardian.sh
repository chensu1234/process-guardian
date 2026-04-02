#!/bin/bash
#
# process-guardian - 进程监护工具
# 自动监控指定进程，异常退出时自动重启，支持指数退避机制
# 作者: Chen Su
# 许可证: MIT
# 兼容: Bash 3.2+ (macOS 默认 bash)
#

set -euo pipefail

# ============================================================
# 颜色定义
# ============================================================
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
CYAN='\033[0;36m'
BOLD='\033[1m'
NC='\033[0m' # No Color

# ============================================================
# 默认配置
# ============================================================
CONFIG_FILE="${CONFIG_FILE:-./config/processes.conf}"
LOG_FILE="${LOG_FILE:-./log/process-guardian.log}"
PID_DIR="${PID_DIR:-./var}"
STATE_DIR="${STATE_DIR:-./var/state}"
INTERVAL="${INTERVAL:-10}"
TIMEOUT="${TIMEOUT:-5}"
MAX_RESTARTS="${MAX_RESTARTS:-10}"
WINDOW_SECS="${WINDOW_SECS:-60}"
NOTIFY_WEBHOOK="${NOTIFY_WEBHOOK:-}"
DRY_RUN="${DRY_RUN:-0}"
VERBOSE="${VERBOSE:-0}"

# ============================================================
# 工具函数
# ============================================================

# 输出彩色日志
log() {
    local level="$1"
    local color="$2"
    shift 2
    local msg="[$(date '+%Y-%m-%d %H:%M:%S')] [$level] $*"
    echo -e "${color}${msg}${NC}" | tee -a "$LOG_FILE"
}

log_info()  { log "INFO"  "$GREEN"  "$@"; }
log_warn()  { log "WARN"  "$YELLOW" "$@"; }
log_error() { log "ERROR" "$RED"    "$@"; }
log_debug() {
    [[ "$VERBOSE" == "1" ]] && log "DEBUG" "$CYAN" "$@";
}

# 获取进程 PID 文件路径
pid_file() {
    local name="$1"
    echo "$PID_DIR/${name}.pid"
}

# 获取进程状态文件路径
state_file() {
    local name="$1"
    echo "$STATE_DIR/${name}.state"
}

# 获取进程 PID
get_pid() {
    local name="$1"
    local f; f=$(pid_file "$name")
    [[ -f "$f" ]] && cat "$f" || echo ""
}

# 检查进程是否在运行
is_running() {
    local pid="$1"
    [[ -z "$pid" ]] && return 1
    kill -0 "$pid" 2>/dev/null
}

# 读取进程状态 (key=value 格式)
get_state() {
    local name="$1"
    local key="$2"
    local f; f=$(state_file "$name")
    [[ ! -f "$f" ]] && return 1
    grep "^${key}=" "$f" 2>/dev/null | cut -d'=' -f2-
}

# 写入进程状态
set_state() {
    local name="$1"
    local key="$2"
    local value="$3"
    local f; f=$(state_file "$name")
    mkdir -p "$STATE_DIR"

    if [[ -f "$f" ]]; then
        # 更新已有键
        if grep -q "^${key}=" "$f" 2>/dev/null; then
            sed -i '' "s|^${key}=.*|${key}=${value}|" "$f"
        else
            echo "${key}=${value}" >> "$f"
        fi
    else
        echo "${key}=${value}" > "$f"
    fi
}

# 读取配置
read_config() {
    [[ ! -f "$CONFIG_FILE" ]] && log_error "配置文件不存在: $CONFIG_FILE" && exit 1

    local in_section=""
    while IFS= read -r line || [[ -n "$line" ]]; do
        # 跳过注释和空行
        [[ "$line" =~ ^[[:space:]]*# ]] && continue
        [[ -z "$line" ]] && continue

        # 解析节 [process:name]
        if [[ "$line" =~ ^\[process:(.+)\] ]]; then
            in_section="${BASH_REMATCH[1]}"
            continue
        fi

        # 跳过非进程节
        [[ -z "$in_section" ]] && continue

        # 解析键值对
        if [[ "$line" =~ ^([a-z_]+)[[:space:]]*=[[:space:]]*(.+)$ ]]; then
            local key="${BASH_REMATCH[1]}"
            local value="${BASH_REMATCH[2]}"
            value="${value//\"/}"
            value="${value//[[:space:]]/}"
            echo "${in_section}|${key}|${value}"
        fi
    done < "$CONFIG_FILE"
}

# 获取进程配置值
get_process_config() {
    local name="$1"
    local key="$2"
    read_config | grep "^${name}|${key}|" | head -1 | cut -d'|' -f3
}

# 获取所有进程名
list_processes() {
    read_config | cut -d'|' -f1 | sort -u
}

# 启动进程
start_process() {
    local name="$1"
    local command="$2"

    log_info "启动进程: $name"
    log_debug "执行命令: $command"

    if [[ "$DRY_RUN" == "1" ]]; then
        log_info "[DryRun] 会启动: $command"
        return 0
    fi

    # 后台启动进程，脱离控制终端
    bash -c "$command" >> "$LOG_FILE" 2>&1 &
    local new_pid=$!

    # 等待进程真正启动
    sleep 1

    if is_running "$new_pid"; then
        echo "$new_pid" > "$(pid_file "$name")"
        log_info "进程启动成功: $name (PID: $new_pid)"
        return 0
    else
        log_error "进程启动失败: $name"
        return 1
    fi
}

# 停止进程
stop_process() {
    local name="$1"
    local pid; pid=$(get_pid "$name")

    [[ -z "$pid" ]] && log_debug "进程未运行: $name" && return 0

    log_info "停止进程: $name (PID: $pid)"

    if [[ "$DRY_RUN" == "1" ]]; then
        log_info "[DryRun] 会停止 PID: $pid"
        return 0
    fi

    # 优雅终止 (SIGTERM)
    kill -TERM "$pid" 2>/dev/null || true
    sleep 2

    # 强制终止 (SIGKILL)
    if is_running "$pid"; then
        log_warn "进程未响应 SIGTERM，发送 SIGKILL"
        kill -KILL "$pid" 2>/dev/null || true
    fi

    rm -f "$(pid_file "$name")"
    log_info "进程已停止: $name"
}

# 重启进程
restart_process() {
    local name="$1"
    local command="$2"
    local policy="$3"

    local pid; pid=$(get_pid "$name")
    local now; now=$(date +%s)

    # 获取当前退避时间
    local backoff; backoff=$(get_state "$name" "backoff" || echo "1")
    backoff="${backoff:-1}"

    # 检查重启策略
    if [[ "$policy" == "never" ]]; then
        log_debug "重启策略为 never，跳过: $name"
        return 0
    fi

    # 获取重启计数
    local count; count=$(get_state "$name" "count" || echo "0")
    local last_ts; last_ts=$(get_state "$name" "last_ts" || echo "0")
    count="${count:-0}"
    last_ts="${last_ts:-0}"

    local elapsed=$(( now - last_ts ))

    # 速率限制检查
    if (( elapsed < WINDOW_SECS )); then
        if (( count >= MAX_RESTARTS )); then
            log_error "进程 $name 重启过于频繁，已达上限 ${MAX_RESTARTS}次/${WINDOW_SECS}秒，暂停监控"
            send_notification "$name" "RATE_LIMITED" "进程重启超过限制"
            return 1
        fi
    else
        # 窗口过期，重置计数
        count=0
        backoff=1
    fi

    # 等待退避
    if (( backoff > 0 )) && (( elapsed < WINDOW_SECS )); then
        log_warn "进程 $name 退避 ${backoff}s 后重启"
        sleep "$backoff"
    fi

    # 更新重启计数和退避
    count=$(( count + 1 ))
    backoff=$(( backoff * 2 < 300 ? backoff * 2 : 300 ))

    # 停止旧进程
    [[ -n "$pid" ]] && stop_process "$name"

    # 启动新进程
    if start_process "$name" "$command"; then
        # 更新状态
        set_state "$name" "count" "$count"
        set_state "$name" "last_ts" "$(date +%s)"
        set_state "$name" "backoff" "$backoff"
        send_notification "$name" "RESTARTED" "进程异常退出后已自动重启"
    else
        log_error "进程重启失败: $name"
        send_notification "$name" "RESTARTED_FAILED" "进程异常退出，重启失败"
    fi
}

# 发送通知
send_notification() {
    local process="$1"
    local status="$2"
    local detail="$3"

    log_warn "通知: $process -> $status: $detail"

    [[ -z "$NOTIFY_WEBHOOK" ]] && return 0

    if [[ "$DRY_RUN" == "1" ]]; then
        log_info "[DryRun] 会发送 Webhook: $NOTIFY_WEBHOOK"
        return 0
    fi

    local hostname; hostname=$(hostname)
    local timestamp; timestamp=$(date -u '+%Y-%m-%dT%H:%M:%SZ')

    curl -s -X POST "$NOTIFY_WEBHOOK" \
        -H 'Content-Type: application/json' \
        -d "{
          \"text\": \"🔔 Process Guardian Alert\",
          \"blocks\": [
            {
              \"type\": \"section\",
              \"text\": {
                \"type\": \"mrkdwn\",
                \"text\": \"*Process:* \`$process\`\\n*Status:* \`$status\`\\n*Detail:* $detail\\n*Host:* \`$hostname\`\\n*Time:* $timestamp\"
              }
            }
          ]
        }" > /dev/null 2>&1 || true
}

# 清理过期状态 (当 elapsed >= WINDOW_SECS)
cleanup_stale_state() {
    local name="$1"
    local last_ts; last_ts=$(get_state "$name" "last_ts" || echo "0")
    last_ts="${last_ts:-0}"
    local now; now=$(date +%s)

    if (( now - last_ts >= WINDOW_SECS )); then
        set_state "$name" "count" "0"
        set_state "$name" "backoff" "1"
    fi
}

# ============================================================
# 帮助信息
# ============================================================
show_help() {
    cat << 'EOF'
process-guardian - 进程监护工具

用法: process-guardian [选项]

选项:
    -c, --config FILE     配置文件路径 (默认: ./config/processes.conf)
    -i, --interval SEC    健康检查间隔秒数 (默认: 10)
    -t, --timeout SEC     进程启动超时秒数 (默认: 5)
    -m, --max-restarts N  窗口内最大重启次数 (默认: 10)
    -w, --window SEC      重启计数窗口秒数 (默认: 60)
        --webhook URL     告警 Webhook URL
    -d, --dry-run         模拟模式，不实际执行操作
    -v, --verbose         输出详细调试信息
    -h, --help            显示帮助信息

示例:
    process-guardian -c /etc/guardian.conf -i 5
    process-guardian --webhook https://hooks.slack.com/xxx -v
    process-guardian --dry-run

EOF
}

# ============================================================
# 主程序
# ============================================================
main() {
    # 解析参数
    while [[ $# -gt 0 ]]; do
        case "$1" in
            -c|--config)
                CONFIG_FILE="$2"
                shift 2
                ;;
            -i|--interval)
                INTERVAL="$2"
                shift 2
                ;;
            -t|--timeout)
                TIMEOUT="$2"
                shift 2
                ;;
            -m|--max-restarts)
                MAX_RESTARTS="$2"
                shift 2
                ;;
            -w|--window)
                WINDOW_SECS="$2"
                shift 2
                ;;
            --webhook)
                NOTIFY_WEBHOOK="$2"
                shift 2
                ;;
            -d|--dry-run)
                DRY_RUN="1"
                shift
                ;;
            -v|--verbose)
                VERBOSE="1"
                shift
                ;;
            -h|--help)
                show_help
                exit 0
                ;;
            *)
                echo "未知选项: $1"
                show_help
                exit 1
                ;;
        esac
    done

    # 确保目录存在
    mkdir -p "$(dirname "$LOG_FILE")"
    mkdir -p "$PID_DIR"
    mkdir -p "$STATE_DIR"

    # 启动横幅
    echo ""
    echo -e "${BOLD}${BLUE}═══════════════════════════════════════════${NC}"
    echo -e "${BOLD}${BLUE}        process-guardian v1.0.0            ${NC}"
    echo -e "${BOLD}${BLUE}═══════════════════════════════════════════${NC}"
    echo ""

    [[ "$DRY_RUN" == "1" ]] && log_warn "===== DRY RUN 模式 ====="

    log_info "========== 进程监护启动 =========="
    log_info "配置文件: $CONFIG_FILE"
    log_info "检查间隔: ${INTERVAL}s"
    log_info "最大重启: ${MAX_RESTARTS}次/${WINDOW_SECS}s"
    [[ -n "$NOTIFY_WEBHOOK" ]] && log_info "Webhook: 已启用"

    # 加载所有进程
    local processes; processes=$(list_processes)
    if [[ -z "$processes" ]]; then
        log_error "配置文件中未找到任何进程定义"
        exit 1
    fi

    log_info "监控进程: $(echo "$processes" | tr '\n' ' ')"

    # 启动所有进程
    for name in $processes; do
        local command; command=$(get_process_config "$name" "command")
        [[ -z "$command" ]] && log_warn "进程 $name 未定义 command，跳过" && continue

        # 检查是否已在运行
        local pid; pid=$(get_pid "$name")
        if is_running "$pid"; then
            log_info "进程已在运行: $name (PID: $pid)"
        else
            start_process "$name" "$command"
        fi
        # 初始化退避值
        set_state "$name" "backoff" "1"
    done

    # 主监控循环
    while true; do
        sleep "$INTERVAL"

        for name in $processes; do
            local command; command=$(get_process_config "$name" "command")
            local policy; policy=$(get_process_config "$name" "restart_policy" || echo "always")
            [[ -z "$command" ]] && continue

            # 清理过期状态
            cleanup_stale_state "$name"

            local pid; pid=$(get_pid "$name")

            if ! is_running "$pid"; then
                if [[ -n "$pid" ]]; then
                    log_warn "进程异常退出: $name (PID: $pid 曾存在)"
                    send_notification "$name" "DOWN" "进程异常退出，尝试重启"
                else
                    log_warn "进程未运行: $name"
                fi
                restart_process "$name" "$command" "$policy"
            else
                log_debug "进程运行正常: $name (PID: $pid)"
            fi
        done
    done
}

main "$@"
