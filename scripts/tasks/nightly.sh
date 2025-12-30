#!/bin/bash
# nightly-task.sh - 夜间定时任务
# 被 cron 调用，向研究助手发送夜间研究任务
# 支持多会话: nightly.sh [-s <session>]

# 获取脚本所在目录
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CONFIG_FILE="$(dirname "$SCRIPT_DIR")/config/crew.conf"
ASSISTANT="$SCRIPT_DIR/assistant.sh"

# ========== 默认配置 ==========
DEFAULT_SESSION="default"
WORK_DIR="$HOME/Project/GalaxyAI/claude-crew"
LOG_DIR="$WORK_DIR/logs"
TASKS_FILE="$WORK_DIR/tasks/tonight.md"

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
LOG_FILE="$LOG_DIR/nightly-${CURRENT_SESSION}.log"

# 确保目录存在
mkdir -p "$LOG_DIR" 2>/dev/null

log() {
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] $1" >> "$LOG_FILE"
}

log "========== 夜间任务开始 [$CURRENT_SESSION] =========="

# 确保助手在运行
$ASSISTANT -s "$CURRENT_SESSION" start

# 等待 Claude 完全启动
sleep 5

# 读取任务文件（如果存在）
if [ -f "$TASKS_FILE" ]; then
    TASK=$(cat "$TASKS_FILE")
    log "从文件读取任务"
else
    # 默认任务
    TASK="开始今晚的研究任务。请：
1. 搜索 AI agents 领域最新进展（最近一周）
2. 总结 3 个最重要的发现
3. 将报告保存到 Daily/reports/night-$(date +%Y-%m-%d).md
4. 完成后告诉我要点摘要"
    log "使用默认任务"
fi

# 发送任务
$ASSISTANT -s "$CURRENT_SESSION" send "$TASK"

log "任务已发送"
log "========== 夜间任务结束 =========="
