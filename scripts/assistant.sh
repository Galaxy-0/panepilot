#!/bin/bash
# research-assistant.sh - 研究助手管理脚本
# 管理持久化的 Claude Code 交互会话（支持多会话）

set -o pipefail  # 管道中的错误也会被捕获

# 获取脚本所在目录
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CONFIG_FILE="$(dirname "$SCRIPT_DIR")/config/crew.conf"

# ========== 默认配置 ==========
# 这些值会被 config/crew.conf 覆盖（如果存在）

DEFAULT_SESSION="default"       # 默认会话名
SESSION_PREFIX="claude-crew"    # tmux 会话前缀
WORK_DIR="$HOME/Project/GalaxyAI/claude-crew"
LOG_DIR="$WORK_DIR/logs"
BASE_STATE_DIR="$WORK_DIR/.crew"
MAX_STATE_BACKUPS=20
QUEUE_DIR="$WORK_DIR/tasks/queue"
GRACEFUL_TIMEOUT=30
RECOVERY_TIMEOUT=60
DEBUG=0

# 当前操作的会话名（可通过 -s 参数指定）
CURRENT_SESSION=""

# ========== 加载配置 ==========
load_config() {
    if [ -f "$CONFIG_FILE" ]; then
        # shellcheck source=/dev/null
        source "$CONFIG_FILE"
        [ "$DEBUG" = "1" ] && echo "[DEBUG] 已加载配置: $CONFIG_FILE"
    fi
}

# 设置会话相关的路径（在确定会话名后调用）
setup_session_paths() {
    local session_name="$1"

    # tmux 会话名
    SESSION="${SESSION_PREFIX}-${session_name}"

    # 会话特定的目录
    STATE_DIR="$BASE_STATE_DIR/sessions/$session_name"
    STATE_FILE="$STATE_DIR/state.md"
    HISTORY_DIR="$STATE_DIR/history"
    SESSION_LOG_DIR="$LOG_DIR/sessions/$session_name"
    LOG_FILE="$LOG_DIR/${session_name}.log"

    [ "$DEBUG" = "1" ] && echo "[DEBUG] 会话: $SESSION, 状态目录: $STATE_DIR"
}

# 立即加载配置
load_config

# 错误处理函数
error() {
    echo "❌ 错误: $1" >&2
    log "ERROR: $1"
    exit "${2:-1}"
}

warn() {
    echo "⚠️ 警告: $1" >&2
    log "WARN: $1"
}

# 日志函数（确保目录存在）
log() {
    mkdir -p "$LOG_DIR" 2>/dev/null
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] $1" >> "$LOG_FILE"
}

# 获取文件修改时间（跨平台兼容）
# macOS: stat -f %m, Linux: stat -c %Y
get_mtime() {
    local file="$1"
    if [ ! -f "$file" ]; then
        echo 0
        return
    fi

    if [[ "$OSTYPE" == "darwin"* ]]; then
        stat -f %m "$file" 2>/dev/null || echo 0
    else
        stat -c %Y "$file" 2>/dev/null || echo 0
    fi
}

# 检查依赖
check_deps() {
    if ! command -v tmux &>/dev/null; then
        error "未找到 tmux，请先安装: brew install tmux"
    fi
    if ! command -v claude &>/dev/null; then
        error "未找到 claude 命令，请确保 Claude Code 已安装并在 PATH 中"
    fi
}

# 确保工作目录存在
ensure_dirs() {
    mkdir -p "$LOG_DIR" 2>/dev/null || warn "无法创建日志目录: $LOG_DIR"
    mkdir -p "$STATE_DIR" 2>/dev/null || warn "无法创建状态目录: $STATE_DIR"
    mkdir -p "$HISTORY_DIR" 2>/dev/null || warn "无法创建历史目录: $HISTORY_DIR"
    mkdir -p "$SESSION_LOG_DIR" 2>/dev/null || warn "无法创建会话日志目录: $SESSION_LOG_DIR"
}

# ========== 状态历史备份 ==========

# 备份当前状态文件
backup_state() {
    if [ ! -f "$STATE_FILE" ]; then
        [ "$DEBUG" = "1" ] && echo "[DEBUG] 无状态文件，跳过备份"
        return 0
    fi

    mkdir -p "$HISTORY_DIR" 2>/dev/null

    local timestamp=$(date +%Y%m%d-%H%M%S)
    local backup_file="$HISTORY_DIR/state-${timestamp}.md"

    if cp "$STATE_FILE" "$backup_file" 2>/dev/null; then
        log "状态已备份: $backup_file"
        [ "$DEBUG" = "1" ] && echo "[DEBUG] 状态已备份: $backup_file"

        # 清理旧备份（保留最近 N 个）
        cleanup_old_backups
        return 0
    else
        warn "状态备份失败"
        return 1
    fi
}

# 清理旧的状态备份
cleanup_old_backups() {
    local backup_count=$(ls -1 "$HISTORY_DIR"/state-*.md 2>/dev/null | wc -l | tr -d ' ')

    if [ "$backup_count" -gt "$MAX_STATE_BACKUPS" ]; then
        local to_delete=$((backup_count - MAX_STATE_BACKUPS))
        local old_files=$(ls -1t "$HISTORY_DIR"/state-*.md 2>/dev/null | tail -n "$to_delete")

        if [ -n "$old_files" ]; then
            echo "$old_files" | xargs rm -f 2>/dev/null
            log "清理 $to_delete 个旧状态备份"
            [ "$DEBUG" = "1" ] && echo "[DEBUG] 清理 $to_delete 个旧状态备份"
        fi
    fi
}

# 列出状态备份历史
list_backups() {
    mkdir -p "$HISTORY_DIR" 2>/dev/null

    local count=$(ls -1 "$HISTORY_DIR"/state-*.md 2>/dev/null | wc -l | tr -d ' ')

    if [ "$count" -eq 0 ]; then
        echo "📭 没有状态备份"
        return 0
    fi

    echo "📋 状态备份历史 ($count 个):"
    echo ""

    local i=1
    for backup in $(ls -1t "$HISTORY_DIR"/state-*.md 2>/dev/null | head -10); do
        local name=$(basename "$backup" .md)
        local size=$(wc -c < "$backup" | tr -d ' ')
        printf "  %2d. %s (%s bytes)\n" "$i" "$name" "$size"
        i=$((i + 1))
    done

    if [ "$count" -gt 10 ]; then
        echo ""
        echo "  ... 还有 $((count - 10)) 个更早的备份"
    fi
}

# 恢复指定的状态备份
restore_backup() {
    local backup_name="$1"

    if [ -z "$backup_name" ]; then
        echo "用法: $0 restore <备份名称>"
        echo "示例: $0 restore state-20251231-120000"
        echo ""
        echo "可用备份:"
        list_backups
        return 1
    fi

    local backup_file="$HISTORY_DIR/${backup_name}.md"

    if [ ! -f "$backup_file" ]; then
        # 尝试添加 state- 前缀
        backup_file="$HISTORY_DIR/state-${backup_name}.md"
    fi

    if [ ! -f "$backup_file" ]; then
        echo "❌ 找不到备份: $backup_name"
        echo ""
        list_backups
        return 1
    fi

    # 先备份当前状态
    if [ -f "$STATE_FILE" ]; then
        backup_state
    fi

    # 恢复
    if cp "$backup_file" "$STATE_FILE" 2>/dev/null; then
        echo "✅ 已恢复状态: $(basename "$backup_file")"
        log "恢复状态备份: $(basename "$backup_file")"
        return 0
    else
        error "恢复失败"
    fi
}

# 启动助手（如果没有运行）
start() {
    check_deps
    ensure_dirs

    if tmux has-session -t "$SESSION" 2>/dev/null; then
        echo "✅ 助手已在运行"
        echo "   使用 '$0 attach' 进入会话"
        return 0
    fi

    echo "🚀 启动研究助手..."

    # 检查工作目录
    if [ ! -d "$WORK_DIR" ]; then
        error "工作目录不存在: $WORK_DIR"
    fi

    # 创建 tmux 会话
    if ! tmux new-session -d -s "$SESSION" -c "$WORK_DIR" "claude" 2>&1; then
        error "无法创建 tmux 会话"
    fi

    # 等待并验证会话创建成功
    sleep 2
    if ! tmux has-session -t "$SESSION" 2>/dev/null; then
        error "会话创建失败，请检查 tmux 和 claude 命令"
    fi

    echo "✅ 助手已启动"
    log "助手启动成功"

    # 如果存在状态文件，自动发送恢复消息并确认
    if [ -f "$STATE_FILE" ]; then
        echo "📂 检测到状态文件，发送恢复指令..."
        sleep 3  # 等待 Claude 完全初始化

        # 记录恢复前的状态文件修改时间
        local state_mtime_before=$(get_mtime "$STATE_FILE")

        # 发送恢复指令，要求确认（使用相对路径）
        # 注意：使用唯一的确认标记 RECOVERY_OK 避免匹配到指令本身
        local relative_state_file=".crew/sessions/$CURRENT_SESSION/state.md"
        tmux send-keys -t "$SESSION" -l -- "请读取 $relative_state_file 了解之前的上下文。恢复后更新状态文件并回复 RECOVERY_OK"
        tmux send-keys -t "$SESSION" C-m
        log "已发送状态恢复指令"

        # 记录发送后的初始输出哈希（用于检测变化）
        sleep 2
        local initial_hash
        if [[ "$OSTYPE" == "darwin"* ]]; then
            initial_hash=$(tmux capture-pane -t "$SESSION" -p 2>/dev/null | tail -20 | md5)
        else
            initial_hash=$(tmux capture-pane -t "$SESSION" -p 2>/dev/null | tail -20 | md5sum | cut -d' ' -f1)
        fi

        # 等待恢复确认
        echo "   等待恢复确认 (最多 ${RECOVERY_TIMEOUT}s)..."
        local recovery_timeout=$RECOVERY_TIMEOUT
        local waited=0
        local confirmed=0

        while [ $waited -lt $recovery_timeout ]; do
            sleep 5
            waited=$((waited + 5))

            # 先检查输出是否有变化
            local current_hash
            if [[ "$OSTYPE" == "darwin"* ]]; then
                current_hash=$(tmux capture-pane -t "$SESSION" -p 2>/dev/null | tail -20 | md5)
            else
                current_hash=$(tmux capture-pane -t "$SESSION" -p 2>/dev/null | tail -20 | md5sum | cut -d' ' -f1)
            fi

            # 只有输出变化后才检查关键词（避免匹配自己的指令）
            if [ "$current_hash" != "$initial_hash" ]; then
                local recent_output=$(tmux capture-pane -t "$SESSION" -p 2>/dev/null | tail -10)
                # 使用唯一标记 RECOVERY_OK，避免误匹配
                if echo "$recent_output" | grep -qi "RECOVERY_OK\|已恢复\|恢复完成"; then
                    echo "   ✅ 恢复确认成功 (${waited}s)"
                    log "恢复确认成功: ${waited}s"
                    confirmed=1
                    break
                fi
                # 更新哈希继续监听
                initial_hash="$current_hash"
            fi

            # 检查状态文件是否更新
            local state_mtime_now=$(get_mtime "$STATE_FILE")
            if [ "$state_mtime_now" -gt "$state_mtime_before" ]; then
                echo "   ✅ 状态文件已更新，恢复成功 (${waited}s)"
                log "恢复确认成功(状态文件更新): ${waited}s"
                confirmed=1
                break
            fi

            printf "   [%2d/%ds]\r" $waited $recovery_timeout
        done

        if [ $confirmed -eq 0 ]; then
            echo "   ⚠️ 恢复确认超时，请手动检查"
            log "恢复确认超时"
        fi
    fi

    echo "   使用 '$0 attach' 进入会话"
}

# 停止助手（优雅关闭）
stop() {
    if ! tmux has-session -t "$SESSION" 2>/dev/null; then
        echo "助手未运行"
        return 0
    fi

    echo "🛑 正在优雅关闭助手..."
    log "开始优雅关闭"

    # 记录关闭前状态文件的修改时间
    local state_mtime_before=0
    if [ -f "$STATE_FILE" ]; then
        state_mtime_before=$(get_mtime "$STATE_FILE")
    fi

    # 发送保存状态请求
    tmux send-keys -t "$SESSION" -l -- "请立即保存状态到 .crew/state.md，我即将关闭会话。保存完成后回复 SAVED"
    tmux send-keys -t "$SESSION" C-m

    # 等待状态文件更新或超时
    echo "   等待状态保存 (最多 ${GRACEFUL_TIMEOUT}s)..."
    local waited=0
    while [ $waited -lt $GRACEFUL_TIMEOUT ]; do
        sleep 2
        waited=$((waited + 2))

        # 检查状态文件是否更新
        if [ -f "$STATE_FILE" ]; then
            local state_mtime_now=$(get_mtime "$STATE_FILE")
            if [ "$state_mtime_now" -gt "$state_mtime_before" ]; then
                echo "   ✅ 状态已保存"
                log "状态文件已更新"
                break
            fi
        fi

        # 显示进度
        printf "   [%2d/%ds]\r" $waited $GRACEFUL_TIMEOUT
    done

    if [ $waited -ge $GRACEFUL_TIMEOUT ]; then
        echo "   ⚠️ 等待超时，强制关闭"
        log "优雅关闭超时"
    fi

    # 备份状态文件（无论是否超时）
    backup_state

    # 关闭会话
    tmux kill-session -t "$SESSION"
    echo "⏹️ 助手已停止"
    log "助手停止"
}

# 强制停止助手（不等待状态保存）
stop-force() {
    if tmux has-session -t "$SESSION" 2>/dev/null; then
        tmux kill-session -t "$SESSION"
        echo "⏹️ 助手已强制停止"
        log "助手强制停止"
    else
        echo "助手未运行"
    fi
}

# 接入会话
attach() {
    if ! tmux has-session -t "$SESSION" 2>/dev/null; then
        echo "❌ 助手未运行，先使用 '$0 start' 启动"
        return 1
    fi

    if ! tmux attach -t "$SESSION"; then
        error "无法接入会话"
    fi
}

# 查看状态
status() {
    echo "📊 会话状态"
    echo "   会话名: $CURRENT_SESSION"
    echo "   tmux: $SESSION"
    echo ""

    if tmux has-session -t "$SESSION" 2>/dev/null; then
        echo "✅ 助手运行中"
        echo "   使用 '$0 attach' 进入"
    else
        echo "⏹️ 助手未运行"
        echo "   使用 '$0 start' 启动"
    fi
}

# 列出所有 Claude Crew 会话
list_sessions() {
    echo "📋 所有 Claude Crew 会话:"
    echo ""

    local running_sessions=$(tmux ls 2>/dev/null | grep "^${SESSION_PREFIX}-" | cut -d: -f1)
    local state_dirs=$(ls -1 "$BASE_STATE_DIR/sessions" 2>/dev/null)

    # 合并运行中和有状态的会话
    local all_sessions=$(echo -e "$running_sessions\n$state_dirs" | sed "s/^${SESSION_PREFIX}-//" | sort -u | grep -v "^$")

    if [ -z "$all_sessions" ]; then
        echo "   没有会话"
        return 0
    fi

    local i=1
    while IFS= read -r session_name; do
        local tmux_name="${SESSION_PREFIX}-${session_name}"
        local state_file="$BASE_STATE_DIR/sessions/$session_name/state.md"

        local status_icon="⏹️"
        local status_text="已停止"

        if tmux has-session -t "$tmux_name" 2>/dev/null; then
            status_icon="✅"
            status_text="运行中"
        fi

        local has_state=""
        if [ -f "$state_file" ]; then
            has_state=" (有状态)"
        fi

        printf "  %2d. %s %-20s %s%s\n" "$i" "$status_icon" "$session_name" "$status_text" "$has_state"
        i=$((i + 1))
    done <<< "$all_sessions"

    echo ""
    echo "使用 '$0 -s <名称> <命令>' 操作特定会话"
}

# 实时监控会话输出（只读）
watch_output() {
    if ! tmux has-session -t "$SESSION" 2>/dev/null; then
        echo "❌ 助手未运行"
        return 1
    fi

    local lines="${1:-30}"  # 默认显示 30 行
    local interval="${2:-2}"  # 默认 2 秒刷新

    echo "👁️ 监控会话输出 (显示最后 $lines 行，每 ${interval}s 刷新)"
    echo "   按 Ctrl+C 退出"
    sleep 1

    # 捕获 Ctrl+C 优雅退出，恢复光标显示
    trap 'tput cnorm; echo ""; echo "监控已停止"; exit 0' INT

    # 隐藏光标减少闪烁
    tput civis 2>/dev/null

    # 只在开始时清屏一次
    clear

    while true; do
        # 先捕获内容到变量
        local content=""
        if tmux has-session -t "$SESSION" 2>/dev/null; then
            content=$(tmux capture-pane -t "$SESSION" -p -S -"$lines" 2>/dev/null)
        else
            tput cnorm
            echo "⚠️ 会话已断开"
            break
        fi

        # 移动光标到左上角（不清屏，避免闪烁）
        tput cup 0 0

        # 输出标题和内容
        echo "═══════════════════════════════════════════════════════════════════"
        printf " Claude Crew Watch - %s | 最后 %s 行\n" "$(date '+%Y-%m-%d %H:%M:%S')" "$lines"
        echo "═══════════════════════════════════════════════════════════════════"
        echo ""
        echo "$content"

        # 清除从当前光标到屏幕底部的内容（处理内容变短的情况）
        tput ed

        sleep "$interval"
    done

    # 恢复光标显示
    tput cnorm 2>/dev/null
}

# 发送任务给助手（不进入会话）
send() {
    if ! tmux has-session -t "$SESSION" 2>/dev/null; then
        echo "⚠️ 助手未运行，先启动..."
        start || error "无法启动助手"
        sleep 3
    fi

    local message="$*"
    if [ -z "$message" ]; then
        echo "用法: $0 send <任务内容>"
        return 1
    fi

    # 再次确认会话存在
    if ! tmux has-session -t "$SESSION" 2>/dev/null; then
        error "会话不存在，发送失败"
    fi

    # 发送消息到 Claude
    # 注意：Enter 发的是 \n（换行），C-m 才是 \r（回车/提交）
    if ! tmux send-keys -t "$SESSION" -l -- "$message" 2>&1; then
        error "发送消息失败"
    fi

    if ! tmux send-keys -t "$SESSION" C-m 2>&1; then
        warn "发送回车失败，消息可能未提交"
    fi

    echo "📤 已发送任务: $message"
    log "发送任务: $message"
}

# 发送任务并等待响应
SEND_WAIT_TIMEOUT=120  # 默认等待超时（秒）

send_wait() {
    local timeout="${1:-$SEND_WAIT_TIMEOUT}"
    shift
    local message="$*"

    if [ -z "$message" ]; then
        echo "用法: $0 send-wait [超时秒数] <任务内容>"
        echo "示例: $0 send-wait 60 '请完成后回复 DONE'"
        return 1
    fi

    if ! tmux has-session -t "$SESSION" 2>/dev/null; then
        echo "⚠️ 助手未运行，先启动..."
        start || error "无法启动助手"
        sleep 3
    fi

    # 记录发送前的输出哈希
    local hash_before=$(tmux capture-pane -t "$SESSION" -p 2>/dev/null | tail -30 | md5sum 2>/dev/null | cut -d' ' -f1)
    if [[ "$OSTYPE" == "darwin"* ]]; then
        hash_before=$(tmux capture-pane -t "$SESSION" -p 2>/dev/null | tail -30 | md5)
    fi

    # 发送消息
    tmux send-keys -t "$SESSION" -l -- "$message"
    tmux send-keys -t "$SESSION" C-m

    echo "📤 已发送，等待响应 (最多 ${timeout}s)..."
    log "发送任务(wait): $message"

    # 等待响应
    local waited=0
    local check_interval=3

    while [ $waited -lt $timeout ]; do
        sleep $check_interval
        waited=$((waited + check_interval))

        # 获取当前输出哈希
        local hash_now
        if [[ "$OSTYPE" == "darwin"* ]]; then
            hash_now=$(tmux capture-pane -t "$SESSION" -p 2>/dev/null | tail -30 | md5)
        else
            hash_now=$(tmux capture-pane -t "$SESSION" -p 2>/dev/null | tail -30 | md5sum | cut -d' ' -f1)
        fi

        # 如果输出变化了，检查是否有完成标记
        if [ "$hash_now" != "$hash_before" ]; then
            local recent_output=$(tmux capture-pane -t "$SESSION" -p 2>/dev/null | tail -10)

            # 检查常见的完成标记
            if echo "$recent_output" | grep -qiE "(DONE|OK|完成|SAVED|PONG|已完成|执行完毕)"; then
                echo "✅ 收到响应 (${waited}s)"
                log "任务响应成功: ${waited}s"
                return 0
            fi

            # 更新哈希，继续等待
            hash_before="$hash_now"
        fi

        printf "   [%3d/%ds]\r" $waited $timeout
    done

    echo ""
    echo "⏱️ 等待超时 (${timeout}s)"
    log "任务响应超时: $message"
    return 1
}

# 发送文件中的任务
send-file() {
    local file="$1"
    if [ -z "$file" ]; then
        echo "用法: $0 send-file <文件路径>"
        return 1
    fi

    if [ ! -f "$file" ]; then
        error "文件不存在: $file"
    fi

    if [ ! -r "$file" ]; then
        error "文件不可读: $file"
    fi

    local content
    content=$(cat "$file") || error "读取文件失败: $file"

    if [ -z "$content" ]; then
        warn "文件内容为空: $file"
    fi

    send "$content"
}

# ========== 任务队列 ==========

# 添加任务到队列
queue_add() {
    local task="$*"
    if [ -z "$task" ]; then
        echo "用法: $0 queue <任务内容>"
        return 1
    fi

    mkdir -p "$QUEUE_DIR" 2>/dev/null

    # 使用时间戳作为文件名，保证顺序
    local timestamp=$(date +%s%N)
    local task_file="$QUEUE_DIR/${timestamp}.task"

    echo "$task" > "$task_file"
    echo "📥 任务已加入队列: $task_file"
    log "任务入队: $task"
}

# 列出队列中的任务
queue_list() {
    mkdir -p "$QUEUE_DIR" 2>/dev/null

    local count=$(find "$QUEUE_DIR" -name "*.task" 2>/dev/null | wc -l | tr -d ' ')

    if [ "$count" -eq 0 ]; then
        echo "📭 队列为空"
        return 0
    fi

    echo "📋 待处理任务 ($count 个):"
    echo ""

    local i=1
    for task_file in $(ls -1 "$QUEUE_DIR"/*.task 2>/dev/null | sort); do
        local preview=$(head -c 60 "$task_file")
        printf "  %d. %s...\n" "$i" "$preview"
        i=$((i + 1))
    done
}

# 获取并处理下一个任务
queue_next() {
    mkdir -p "$QUEUE_DIR" 2>/dev/null

    # 获取最早的任务文件
    local next_task=$(ls -1 "$QUEUE_DIR"/*.task 2>/dev/null | sort | head -1)

    if [ -z "$next_task" ] || [ ! -f "$next_task" ]; then
        echo "📭 队列为空"
        return 1
    fi

    local content=$(cat "$next_task")

    # 发送任务
    send "$content"

    # 移动到已处理目录
    local done_dir="$QUEUE_DIR/done"
    mkdir -p "$done_dir" 2>/dev/null
    mv "$next_task" "$done_dir/" 2>/dev/null

    log "从队列发送任务: $(basename "$next_task")"
}

# 清空队列
queue_clear() {
    mkdir -p "$QUEUE_DIR" 2>/dev/null

    local count=$(find "$QUEUE_DIR" -name "*.task" 2>/dev/null | wc -l | tr -d ' ')

    if [ "$count" -eq 0 ]; then
        echo "📭 队列已经是空的"
        return 0
    fi

    rm -f "$QUEUE_DIR"/*.task 2>/dev/null
    echo "🗑️ 已清空 $count 个任务"
    log "清空队列: $count 个任务"
}

# 帮助信息
help() {
    cat << EOF
🔬 研究助手管理器（支持多会话）

用法: $0 [-s <会话名>] <命令>

选项:
  -s <名称>   指定会话名 (默认: $DEFAULT_SESSION)

命令:
  start       启动助手（在 tmux 中运行 Claude Code）
  stop        优雅停止助手（等待状态保存）
  stop-force  强制停止助手（不等待）
  attach      进入助手会话（交互对话）
  status      查看当前会话状态
  list        列出所有会话
  watch       实时监控助手输出（只读）
  send <msg>  发送任务给助手（不进入会话）
  send-wait   发送任务并等待响应
  send-file   从文件发送任务
  queue <msg> 添加任务到队列（稍后执行）
  queue-list  查看队列中的任务
  queue-next  执行队列中下一个任务
  queue-clear 清空任务队列
  backups     查看状态备份历史
  restore     恢复指定的状态备份
  help        显示此帮助

示例:
  $0 start                        # 启动默认会话
  $0 -s research start            # 启动名为 research 的会话
  $0 -s project-a attach          # 进入 project-a 会话
  $0 list                         # 列出所有会话
  $0 -s research send "分析论文"   # 向 research 会话发送任务
  $0 watch                        # 监控默认会话输出
  $0 -s dev watch 50              # 监控 dev 会话最后50行

快捷键（在 tmux 会话内）:
  Ctrl+b, d   分离会话（后台运行）
  Ctrl+b, [   进入滚动模式（查看历史）
  q           退出滚动模式
EOF
}

# ========== 主入口 ==========

# 解析 -s 选项
while getopts "s:h" opt; do
    case $opt in
        s) CURRENT_SESSION="$OPTARG" ;;
        h) help; exit 0 ;;
        *) help; exit 1 ;;
    esac
done
shift $((OPTIND - 1))

# 设置会话名（如未指定则使用默认）
CURRENT_SESSION="${CURRENT_SESSION:-$DEFAULT_SESSION}"

# 初始化会话路径
setup_session_paths "$CURRENT_SESSION"

# 命令分发
case "$1" in
    start)       start ;;
    stop)        stop ;;
    stop-force)  stop-force ;;
    attach)      attach ;;
    status)      status ;;
    list)        list_sessions ;;
    watch)       watch_output "$2" "$3" ;;
    send)        shift; send "$@" ;;
    send-wait)   shift; send_wait "$@" ;;
    send-file)   send-file "$2" ;;
    queue)       shift; queue_add "$@" ;;
    queue-list)  queue_list ;;
    queue-next)  queue_next ;;
    queue-clear) queue_clear ;;
    backups)     list_backups ;;
    restore)     restore_backup "$2" ;;
    help|--help|-h) help ;;
    *)
        if [ -z "$1" ]; then
            status
        else
            echo "未知命令: $1"
            echo "使用 '$0 help' 查看帮助"
        fi
        ;;
esac
