#!/bin/bash
# assistant-keepalive.sh - 助手保活 & 健康维护
# 建议每小时运行一次 (cron)
# 支持多会话: keepalive.sh [-s <session>]

# 获取脚本所在目录
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CONFIG_FILE="$(dirname "$SCRIPT_DIR")/config/crew.conf"
ASSISTANT="$SCRIPT_DIR/assistant.sh"

# ========== 默认配置 ==========
DEFAULT_SESSION="default"
SESSION_PREFIX="claude-crew"
WORK_DIR="$HOME/Project/GalaxyAI/claude-crew"
LOG_DIR="$WORK_DIR/logs"
BASE_STATE_DIR="$WORK_DIR/.crew"
COMPACT_INTERVAL=21600  # 6 小时
LOG_RETENTION_DAYS=7
MAX_STATE_BACKUPS=20

# 当前会话名
CURRENT_SESSION=""

# ========== 加载配置 ==========
if [ -f "$CONFIG_FILE" ]; then
    # shellcheck source=/dev/null
    source "$CONFIG_FILE"
fi

# 解析 -s 选项
while getopts "s:" opt; do
    case $opt in
        s) CURRENT_SESSION="$OPTARG" ;;
        *) echo "用法: $0 [-s <会话名>]"; exit 1 ;;
    esac
done

# 设置会话名
CURRENT_SESSION="${CURRENT_SESSION:-$DEFAULT_SESSION}"

# 设置会话相关路径
SESSION="${SESSION_PREFIX}-${CURRENT_SESSION}"
STATE_DIR="$BASE_STATE_DIR/sessions/$CURRENT_SESSION"
STATE_FILE="$STATE_DIR/state.md"
HISTORY_DIR="$STATE_DIR/history"
LAST_COMPACT_FILE="$BASE_STATE_DIR/sessions/$CURRENT_SESSION/.last-compact"
LAST_ROTATE_FILE="$WORK_DIR/.state/last-rotate"  # 日志轮转是全局的
LOG_FILE="$LOG_DIR/keepalive-${CURRENT_SESSION}.log"

# 确保目录存在
mkdir -p "$LOG_DIR" 2>/dev/null
mkdir -p "$WORK_DIR/.state" 2>/dev/null
mkdir -p "$STATE_DIR" 2>/dev/null

log() {
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] $1" >> "$LOG_FILE"
}

# 检查会话是否存活
check_alive() {
    tmux has-session -t "$SESSION" 2>/dev/null
}

# ========== 心跳检测 ==========
HEARTBEAT_TIMEOUT=60  # 等待心跳响应的超时时间（秒）
LAST_HEARTBEAT_FILE="$STATE_DIR/.last-heartbeat"

# 获取会话最新输出的哈希值（跨平台）
get_pane_hash() {
    local content=$(tmux capture-pane -t "$SESSION" -p 2>/dev/null | tail -20)
    if [[ "$OSTYPE" == "darwin"* ]]; then
        echo "$content" | md5
    else
        echo "$content" | md5sum | cut -d' ' -f1
    fi
}

# 心跳检测：发送简单消息，检查是否有响应
check_heartbeat() {
    if ! check_alive; then
        return 1  # 会话不存在
    fi

    log "执行心跳检测..."

    # 记录当前输出哈希
    local hash_before=$(get_pane_hash)

    # 发送心跳消息
    tmux send-keys -t "$SESSION" -l -- "心跳检测：请回复 PONG"
    tmux send-keys -t "$SESSION" C-m

    # 等待响应
    local waited=0
    while [ $waited -lt $HEARTBEAT_TIMEOUT ]; do
        sleep 5
        waited=$((waited + 5))

        local hash_now=$(get_pane_hash)
        if [ "$hash_now" != "$hash_before" ]; then
            log "✅ 心跳响应正常 (${waited}s)"
            date +%s > "$LAST_HEARTBEAT_FILE"
            return 0
        fi
    done

    log "⚠️ 心跳超时 (${HEARTBEAT_TIMEOUT}s 无响应)"
    return 2  # 超时
}

# 检查是否需要心跳检测（每次运行都检测）
need_heartbeat() {
    # 如果上次心跳超过 1 小时，需要重新检测
    if [ ! -f "$LAST_HEARTBEAT_FILE" ]; then
        return 0
    fi

    local last=$(cat "$LAST_HEARTBEAT_FILE")
    local now=$(date +%s)
    local diff=$((now - last))
    local one_hour=3600

    [ $diff -gt $one_hour ]
}

# 检查上次 compact 时间
need_compact() {
    if [ ! -f "$LAST_COMPACT_FILE" ]; then
        return 0  # 从未 compact，需要
    fi

    local last=$(cat "$LAST_COMPACT_FILE")
    local now=$(date +%s)
    local diff=$((now - last))

    [ $diff -gt $COMPACT_INTERVAL ]
}

# ========== 日志轮转 ==========

# 检查是否需要日志轮转（每天一次）
need_rotate() {
    if [ ! -f "$LAST_ROTATE_FILE" ]; then
        return 0  # 从未轮转，需要
    fi

    local last_date=$(cat "$LAST_ROTATE_FILE")
    local today=$(date +%Y-%m-%d)

    [ "$last_date" != "$today" ]
}

# 执行日志轮转
do_rotate() {
    local today=$(date +%Y-%m-%d)
    local archive_dir="$LOG_DIR/archive"
    local rotated_count=0

    mkdir -p "$archive_dir" 2>/dev/null

    # 轮转各个日志文件（使用 mv 避免竞态条件）
    for log_file in "$LOG_DIR"/*.log; do
        [ -f "$log_file" ] || continue

        local basename=$(basename "$log_file" .log)
        local archive_file="$archive_dir/${basename}-${today}.log"

        # 如果今天的归档文件不存在，则移动当前日志
        if [ ! -f "$archive_file" ]; then
            # mv 是原子操作，不会丢失数据
            if mv "$log_file" "$archive_file" 2>/dev/null; then
                # 创建新的空日志文件
                touch "$log_file" 2>/dev/null
                rotated_count=$((rotated_count + 1))
            fi
        fi
    done

    # 清理旧日志
    local deleted_count=0
    if [ -d "$archive_dir" ]; then
        deleted_count=$(find "$archive_dir" -name "*.log" -type f -mtime +"$LOG_RETENTION_DAYS" 2>/dev/null | wc -l | tr -d ' ')
        find "$archive_dir" -name "*.log" -type f -mtime +"$LOG_RETENTION_DAYS" -delete 2>/dev/null
    fi

    # 记录轮转时间
    echo "$today" > "$LAST_ROTATE_FILE"

    # 记录日志（此时已经是新文件）
    log "日志轮转完成: 归档 $rotated_count 个文件, 清理 $deleted_count 个过期文件"
}

# ========== 状态历史备份 ==========

# 备份当前状态文件
backup_state() {
    if [ ! -f "$STATE_FILE" ]; then
        return 0
    fi

    mkdir -p "$HISTORY_DIR" 2>/dev/null

    local timestamp=$(date +%Y%m%d-%H%M%S)
    local backup_file="$HISTORY_DIR/state-${timestamp}.md"

    if cp "$STATE_FILE" "$backup_file" 2>/dev/null; then
        log "状态已备份: $backup_file"

        # 清理旧备份
        local backup_count=$(ls -1 "$HISTORY_DIR"/state-*.md 2>/dev/null | wc -l | tr -d ' ')
        if [ "$backup_count" -gt "$MAX_STATE_BACKUPS" ]; then
            local to_delete=$((backup_count - MAX_STATE_BACKUPS))
            local old_files=$(ls -1t "$HISTORY_DIR"/state-*.md 2>/dev/null | tail -n "$to_delete")
            if [ -n "$old_files" ]; then
                echo "$old_files" | xargs rm -f 2>/dev/null
                log "清理 $to_delete 个旧状态备份"
            fi
        fi
    fi
}

# 执行 compact
do_compact() {
    log "执行 /compact 压缩上下文"

    # 先备份当前状态
    backup_state

    # 让 Claude 保存状态
    tmux send-keys -t "$SESSION" -l -- "请立即更新 .crew/state.md 保存当前状态，然后回复 SAVED"
    tmux send-keys -t "$SESSION" C-m
    sleep 30  # 等待保存完成

    # compact 后再备份一次（保存更新后的状态）
    backup_state

    tmux send-keys -t "$SESSION" -l -- "/compact"
    tmux send-keys -t "$SESSION" C-m
    date +%s > "$LAST_COMPACT_FILE"
    sleep 10  # 等待 compact 完成
}

# ========== 会话输出捕获 ==========
SESSION_LOG_DIR="$LOG_DIR/sessions/$CURRENT_SESSION"
LAST_CAPTURE_FILE="$STATE_DIR/.last-capture"
CAPTURE_INTERVAL=3600  # 每小时捕获一次

# 检查是否需要捕获会话输出
need_capture() {
    if [ ! -f "$LAST_CAPTURE_FILE" ]; then
        return 0
    fi

    local last=$(cat "$LAST_CAPTURE_FILE")
    local now=$(date +%s)
    local diff=$((now - last))

    [ $diff -gt $CAPTURE_INTERVAL ]
}

# 捕获会话输出到日志文件
do_capture() {
    if ! check_alive; then
        return 1
    fi

    mkdir -p "$SESSION_LOG_DIR" 2>/dev/null

    local timestamp=$(date +%Y%m%d-%H%M%S)
    local capture_file="$SESSION_LOG_DIR/session-${timestamp}.log"

    # 捕获完整会话历史（-S - 表示从最开始）
    if tmux capture-pane -t "$SESSION" -p -S - > "$capture_file" 2>/dev/null; then
        local lines=$(wc -l < "$capture_file" | tr -d ' ')
        log "会话输出已捕获: $capture_file ($lines 行)"
        date +%s > "$LAST_CAPTURE_FILE"

        # 清理旧的会话日志（保留最近 24 个，约 1 天）
        local old_files=$(ls -1t "$SESSION_LOG_DIR"/session-*.log 2>/dev/null | tail -n +25)
        if [ -n "$old_files" ]; then
            echo "$old_files" | xargs rm -f 2>/dev/null
            log "清理旧会话日志"
        fi
    else
        log "⚠️ 会话输出捕获失败"
    fi
}

# ========== 主逻辑 ==========

log "========== 保活检查 [$CURRENT_SESSION] =========="

# 日志轮转（每天一次）
if need_rotate; then
    do_rotate
fi

# 会话检查
if check_alive; then
    log "✅ 会话存活"

    # 心跳检测（每小时一次）
    if need_heartbeat; then
        if ! check_heartbeat; then
            log "❌ 心跳检测失败，可能卡住，尝试重启"
            $ASSISTANT -s "$CURRENT_SESSION" stop-force
            sleep 2
            $ASSISTANT -s "$CURRENT_SESSION" start
            sleep 5
            $ASSISTANT -s "$CURRENT_SESSION" send "会话因心跳检测失败重启。请先读取 $STATE_FILE 恢复状态。"
        fi
    fi

    # 会话输出捕获（每小时一次）
    if need_capture; then
        do_capture
    fi

    # 检查是否需要 compact（心跳正常才执行）
    if need_compact; then
        log "⚠️ 上下文可能过大，执行 compact"
        do_compact
    fi
else
    log "❌ 会话已断开，重新启动"
    $ASSISTANT -s "$CURRENT_SESSION" start
    sleep 5

    # 发送恢复消息，引导读取状态文件
    $ASSISTANT -s "$CURRENT_SESSION" send "会话刚重启。请先读取 $STATE_FILE 恢复之前的工作状态，然后继续未完成的任务。"
fi

log "========== 检查完成 =========="
