#!/bin/bash
# assistant-keepalive.sh - 助手保活 & 健康维护
# 建议每小时运行一次 (cron)

# 获取脚本所在目录
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CONFIG_FILE="$(dirname "$SCRIPT_DIR")/config/crew.conf"
ASSISTANT="$SCRIPT_DIR/assistant.sh"

# ========== 默认配置 ==========
SESSION_NAME="research-assistant"
WORK_DIR="$HOME/Project/GalaxyAI/claude-crew"
LOG_DIR="$WORK_DIR/logs"
LAST_COMPACT_FILE="$WORK_DIR/.state/last-compact"
LAST_ROTATE_FILE="$WORK_DIR/.state/last-rotate"
COMPACT_INTERVAL=21600  # 6 小时
LOG_RETENTION_DAYS=7

# ========== 加载配置 ==========
if [ -f "$CONFIG_FILE" ]; then
    # shellcheck source=/dev/null
    source "$CONFIG_FILE"
fi
SESSION="$SESSION_NAME"
LOG_FILE="$LOG_DIR/keepalive.log"

# 确保目录存在
mkdir -p "$LOG_DIR" 2>/dev/null
mkdir -p "$(dirname "$LAST_COMPACT_FILE")" 2>/dev/null
mkdir -p "$(dirname "$LAST_ROTATE_FILE")" 2>/dev/null

log() {
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] $1" >> "$LOG_FILE"
}

# 检查会话是否存活
check_alive() {
    tmux has-session -t "$SESSION" 2>/dev/null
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

# 执行 compact
do_compact() {
    log "执行 /compact 压缩上下文"
    # 先让 Claude 保存状态
    tmux send-keys -t "$SESSION" -l -- "请立即更新 .crew/state.md 保存当前状态，然后回复 SAVED"
    tmux send-keys -t "$SESSION" C-m
    sleep 30  # 等待保存完成
    tmux send-keys -t "$SESSION" -l -- "/compact"
    tmux send-keys -t "$SESSION" C-m
    date +%s > "$LAST_COMPACT_FILE"
    sleep 10  # 等待 compact 完成
}

# ========== 主逻辑 ==========

log "========== 保活检查 =========="

# 日志轮转（每天一次）
if need_rotate; then
    do_rotate
fi

# 会话检查
if check_alive; then
    log "✅ 会话存活"

    # 检查是否需要 compact
    if need_compact; then
        log "⚠️ 上下文可能过大，执行 compact"
        do_compact
    fi
else
    log "❌ 会话已断开，重新启动"
    $ASSISTANT start
    sleep 5

    # 发送恢复消息，引导读取状态文件
    $ASSISTANT send "会话刚重启。请先读取 .crew/state.md 恢复之前的工作状态，然后继续未完成的任务。"
fi

log "========== 检查完成 =========="
