#!/bin/bash
# skill-snapshot scan - 扫描技能和MCP配置，判断哪些需要备份

SKILLS_DIR="$HOME/.claude/skills"
LOCAL_REPO="$HOME/.claude/skill-snapshots"
CLAUDE_JSON="$HOME/.claude.json"

# 忽略规则
SKIP_REASONS=()

# ============ MCP 配置扫描 ============
scan_mcp() {
    echo "=== MCP 配置 ==="

    # Windows 兼容路径
    local CLAUDE_JSON_WIN
    if [[ "$OSTYPE" == "msys"* ]] || [[ "$OSTYPE" == "cygwin"* ]]; then
        CLAUDE_JSON_WIN=$(cygpath -w "$CLAUDE_JSON" 2>/dev/null || echo "$CLAUDE_JSON")
    else
        CLAUDE_JSON_WIN="$CLAUDE_JSON"
    fi

    if [ ! -f "$CLAUDE_JSON" ]; then
        echo "  未找到 ~/.claude.json"
        echo ""
        return
    fi

    # 检查是否有 mcpServers 配置
    if ! grep -q '"mcpServers"' "$CLAUDE_JSON" 2>/dev/null; then
        echo "  未配置任何 MCP 服务器"
        echo ""
        return
    fi

    echo "当前配置的 MCP 服务器:"

    # 使用 python 解析 JSON（更可靠）
    python3 << 'PYTHON_SCRIPT'
import json
import sys
import os

# 获取用户主目录（跨平台）
home = os.path.expanduser("~")
claude_json = os.path.join(home, ".claude.json")

try:
    with open(claude_json, 'r', encoding='utf-8') as f:
        data = json.load(f)
    servers = data.get('mcpServers', {})
    if not servers:
        print('  (无)')
    else:
        for name, config in servers.items():
            server_type = config.get('type', 'unknown')
            print(f'  - {name} ({server_type})')
except Exception as e:
    print(f'  解析错误: {e}', file=sys.stderr)
PYTHON_SCRIPT

    # 检查 MCP 快照状态
    if [ -d "$LOCAL_REPO/.git" ]; then
        cd "$LOCAL_REPO"
        latest=$(git tag -l "mcp-config/v*" 2>/dev/null | sort -V | tail -1)
        if [ -n "$latest" ]; then
            echo "MCP快照状态: [已有: $latest]"
        else
            echo "MCP快照状态: [未备份]"
        fi
    else
        echo "MCP快照状态: [仓库未初始化]"
    fi

    echo ""
}

check_skill() {
    local skill_path="${1%/}"  # 去掉尾部斜杠
    local skill_name="$(basename "$skill_path")"

    # 规则 1: archive 目录
    if [ "$skill_name" = "archive" ]; then
        echo "SKIP|$skill_name|归档目录"
        return
    fi

    # 规则 2: 符号链接（外部安装）
    if [ -L "$skill_path" ]; then
        echo "SKIP|$skill_name|符号链接（外部安装）"
        return
    fi

    # 规则 3: 快照工具本身
    if [ "$skill_name" = "skill-snapshot" ]; then
        echo "SKIP|$skill_name|快照工具本身"
        return
    fi

    # 规则 4: 包含 .git（自带版本控制）
    if [ -d "$skill_path/.git" ]; then
        echo "SKIP|$skill_name|自带 Git 版本控制"
        return
    fi

    # 规则 5: 包含 .venv 或 node_modules（大量依赖）
    if [ -d "$skill_path/.venv" ] || [ -d "$skill_path/node_modules" ]; then
        echo "SKIP|$skill_name|包含依赖目录 (.venv/node_modules)"
        return
    fi

    # 规则 6: 体积超过 10MB
    local size_kb=$(du -sk "$skill_path" 2>/dev/null | cut -f1)
    if [ "$size_kb" -gt 10240 ]; then
        local size_mb=$((size_kb / 1024))
        echo "SKIP|$skill_name|体积过大 (${size_mb}MB > 10MB)"
        return
    fi

    # 规则 7: 没有 SKILL.md（可能不是有效技能）
    if [ ! -f "$skill_path/SKILL.md" ]; then
        echo "SKIP|$skill_name|缺少 SKILL.md"
        return
    fi

    # 通过所有检查，需要备份
    local files=$(find "$skill_path" -type f ! -name '.DS_Store' | wc -l | tr -d ' ')
    local size=$(du -sh "$skill_path" 2>/dev/null | cut -f1)

    # 检查是否已有快照
    local has_snapshot=""
    if [ -d "$LOCAL_REPO/.git" ]; then
        cd "$LOCAL_REPO"
        local latest=$(git tag -l "$skill_name/v*" 2>/dev/null | sort -V | tail -1)
        if [ -n "$latest" ]; then
            has_snapshot="$latest"
        fi
    fi

    echo "BACKUP|$skill_name|$files files, $size|$has_snapshot"
}

# 先扫描 MCP 配置
scan_mcp

echo "=== 技能快照扫描 ==="
echo ""

# 收集结果
BACKUP_LIST=()
SKIP_LIST=()

for skill_dir in "$SKILLS_DIR"/*/; do
    [ -d "$skill_dir" ] || continue
    result=$(check_skill "$skill_dir")

    type=$(echo "$result" | cut -d'|' -f1)
    if [ "$type" = "BACKUP" ]; then
        BACKUP_LIST+=("$result")
    else
        SKIP_LIST+=("$result")
    fi
done

# 输出需要备份的
echo "【需要备份】"
if [ ${#BACKUP_LIST[@]} -eq 0 ]; then
    echo "  (无)"
else
    for item in "${BACKUP_LIST[@]}"; do
        name=$(echo "$item" | cut -d'|' -f2)
        info=$(echo "$item" | cut -d'|' -f3)
        snapshot=$(echo "$item" | cut -d'|' -f4)
        if [ -n "$snapshot" ]; then
            echo "  ✓ $name ($info) [已有: $snapshot]"
        else
            echo "  ○ $name ($info) [未备份]"
        fi
    done
fi

echo ""
echo "【跳过】"
if [ ${#SKIP_LIST[@]} -eq 0 ]; then
    echo "  (无)"
else
    for item in "${SKIP_LIST[@]}"; do
        name=$(echo "$item" | cut -d'|' -f2)
        reason=$(echo "$item" | cut -d'|' -f3)
        echo "  ✗ $name - $reason"
    done
fi

# 统计
echo ""
echo "----------------------------------------"
echo "需要备份: ${#BACKUP_LIST[@]} 个"
echo "跳过: ${#SKIP_LIST[@]} 个"

# 检查未备份的
NEED_BACKUP=()
for item in "${BACKUP_LIST[@]}"; do
    snapshot=$(echo "$item" | cut -d'|' -f4)
    if [ -z "$snapshot" ]; then
        name=$(echo "$item" | cut -d'|' -f2)
        NEED_BACKUP+=("$name")
    fi
done

if [ ${#NEED_BACKUP[@]} -gt 0 ]; then
    echo ""
    echo "【待备份】${#NEED_BACKUP[@]} 个技能尚未创建快照:"
    for name in "${NEED_BACKUP[@]}"; do
        echo "  - $name"
    done
fi
