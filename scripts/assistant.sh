#!/bin/bash
# research-assistant.sh - 研究助手管理脚本
# 管理一个持久化的 Claude Code 交互会话

SESSION="research-assistant"
WORK_DIR="$HOME/Project/GalaxyAI/claude-crew"
LOG_FILE="$HOME/Project/GalaxyAI/claude-crew/logs/assistant.log"
STATE_FILE="$WORK_DIR/.crew/state.md"
GRACEFUL_TIMEOUT=30  # 优雅关闭等待时间（秒）

log() {
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] $1" >> "$LOG_FILE"
}

# 启动助手（如果没有运行）
start() {
    if tmux has-session -t "$SESSION" 2>/dev/null; then
        echo "✅ 助手已在运行"
        echo "   使用 '$0 attach' 进入会话"
    else
        echo "🚀 启动研究助手..."
        tmux new-session -d -s "$SESSION" -c "$WORK_DIR" "claude"
        sleep 2
        echo "✅ 助手已启动"
        echo "   使用 '$0 attach' 进入会话"
        log "助手启动"
    fi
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
        state_mtime_before=$(stat -f %m "$STATE_FILE" 2>/dev/null || echo 0)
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
            local state_mtime_now=$(stat -f %m "$STATE_FILE" 2>/dev/null || echo 0)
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
    if tmux has-session -t "$SESSION" 2>/dev/null; then
        tmux attach -t "$SESSION"
    else
        echo "❌ 助手未运行，先使用 '$0 start' 启动"
    fi
}

# 查看状态
status() {
    if tmux has-session -t "$SESSION" 2>/dev/null; then
        echo "✅ 助手运行中"
        echo "   会话: $SESSION"
        echo "   使用 '$0 attach' 进入"
    else
        echo "⏹️ 助手未运行"
        echo "   使用 '$0 start' 启动"
    fi
}

# 发送任务给助手（不进入会话）
send() {
    if ! tmux has-session -t "$SESSION" 2>/dev/null; then
        echo "❌ 助手未运行，先启动..."
        start
        sleep 3
    fi

    local message="$*"
    if [ -z "$message" ]; then
        echo "用法: $0 send <任务内容>"
        exit 1
    fi

    # 发送消息到 Claude
    # 注意：Enter 发的是 \n（换行），C-m 才是 \r（回车/提交）
    tmux send-keys -t "$SESSION" -l -- "$message"
    tmux send-keys -t "$SESSION" C-m
    echo "📤 已发送任务: $message"
    log "发送任务: $message"
}

# 发送文件中的任务
send-file() {
    local file="$1"
    if [ ! -f "$file" ]; then
        echo "❌ 文件不存在: $file"
        exit 1
    fi

    local content=$(cat "$file")
    send "$content"
}

# 帮助信息
help() {
    cat << EOF
🔬 研究助手管理器

用法: $0 <命令>

命令:
  start       启动助手（在 tmux 中运行 Claude Code）
  stop        优雅停止助手（等待状态保存）
  stop-force  强制停止助手（不等待）
  attach      进入助手会话（交互对话）
  status      查看助手状态
  send <msg>  发送任务给助手（不进入会话）
  send-file   从文件发送任务
  help        显示此帮助

示例:
  $0 start                        # 启动助手
  $0 attach                       # 进入对话
  $0 send "分析今天的论文"          # 发送任务
  $0 send-file ~/tasks/today.md   # 从文件发送

快捷键（在 tmux 会话内）:
  Ctrl+b, d   分离会话（后台运行）
  Ctrl+b, [   进入滚动模式（查看历史）
  q           退出滚动模式
EOF
}

# 主入口
case "$1" in
    start)      start ;;
    stop)       stop ;;
    stop-force) stop-force ;;
    attach)     attach ;;
    status)     status ;;
    send)       shift; send "$@" ;;
    send-file)  send-file "$2" ;;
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
