#!/bin/bash
# skill-snapshot save-mcp - 保存MCP配置快照

LOCAL_REPO="$HOME/.claude/skill-snapshots"
CLAUDE_JSON="$HOME/.claude.json"
MCP_DIR="$LOCAL_REPO/mcp-config"
MESSAGE="${1:-$(date '+%Y-%m-%d %H:%M')}"

# 检查仓库是否初始化
if [ ! -d "$LOCAL_REPO/.git" ]; then
    echo "错误: 仓库未初始化，请先执行 init"
    exit 1
fi

# 检查 claude.json 是否存在
if [ ! -f "$CLAUDE_JSON" ]; then
    echo "错误: 未找到 ~/.claude.json"
    exit 1
fi

# 检查是否有 mcpServers 配置
if ! grep -q '"mcpServers"' "$CLAUDE_JSON" 2>/dev/null; then
    echo "错误: ~/.claude.json 中没有 mcpServers 配置"
    exit 1
fi

# 拉取最新
cd "$LOCAL_REPO"
git pull --quiet 2>/dev/null || true

# 获取下一个版本号
LATEST=$(git tag -l "mcp-config/v*" 2>/dev/null | sort -V | tail -1)
if [ -z "$LATEST" ]; then
    NEXT_VERSION="v1"
else
    CURRENT_NUM=$(echo "$LATEST" | sed 's/mcp-config\/v//')
    NEXT_NUM=$((CURRENT_NUM + 1))
    NEXT_VERSION="v$NEXT_NUM"
fi

# 创建 mcp-config 目录
mkdir -p "$MCP_DIR"

# 提取并保存 MCP 配置
python3 << PYTHON_SCRIPT
import json
import sys
import os
from datetime import datetime

try:
    home = os.path.expanduser("~")
    claude_json = os.path.join(home, ".claude.json")
    mcp_dir = os.path.join(home, ".claude", "skill-snapshots", "mcp-config")

    with open(claude_json, 'r', encoding='utf-8') as f:
        data = json.load(f)

    mcp_servers = data.get('mcpServers', {})

    backup = {
        'mcpServers': mcp_servers,
        '_backup_info': {
            'source_file': '~/.claude.json',
            'backup_date': datetime.now().strftime('%Y-%m-%d %H:%M:%S'),
            'version': '$NEXT_VERSION',
            'description': '$MESSAGE'
        }
    }

    output_file = os.path.join(mcp_dir, "mcp-servers.json")
    with open(output_file, 'w', encoding='utf-8') as f:
        json.dump(backup, f, indent=2, ensure_ascii=False)

    # 输出服务器列表
    print('已备份的 MCP 服务器:')
    for name, config in mcp_servers.items():
        server_type = config.get('type', 'unknown')
        print(f'  - {name} ({server_type})')

except Exception as e:
    print(f'错误: {e}', file=sys.stderr)
    sys.exit(1)
PYTHON_SCRIPT

if [ $? -ne 0 ]; then
    echo "保存失败"
    exit 1
fi

# 更新 README
cat > "$MCP_DIR/README.md" << EOF
# MCP Configuration Backup

此目录包含 Claude Code 的 MCP (Model Context Protocol) 服务器配置备份。

## 当前版本

- **版本**: $NEXT_VERSION
- **备份时间**: $(date '+%Y-%m-%d %H:%M:%S')
- **说明**: $MESSAGE

## 恢复方法

如需恢复 MCP 配置，运行:
\`\`\`
/skill-snapshot restore-mcp $NEXT_VERSION
\`\`\`

或手动将 \`mcp-servers.json\` 中的 \`mcpServers\` 部分复制到 \`~/.claude.json\` 文件中。
EOF

# Git 提交
git add mcp-config/
git commit -m "MCP config backup: $MESSAGE" --quiet
git tag "mcp-config/$NEXT_VERSION"
git push --quiet
git push --tags --quiet

echo ""
echo "已保存 MCP 快照: mcp-config/$NEXT_VERSION"
echo "说明: $MESSAGE"
