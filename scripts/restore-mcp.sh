#!/bin/bash
# skill-snapshot restore-mcp - 恢复MCP配置

LOCAL_REPO="$HOME/.claude/skill-snapshots"
CLAUDE_JSON="$HOME/.claude.json"
MCP_DIR="$LOCAL_REPO/mcp-config"
VERSION="$1"

# 检查仓库是否初始化
if [ ! -d "$LOCAL_REPO/.git" ]; then
    echo "错误: 仓库未初始化，请先执行 init"
    exit 1
fi

cd "$LOCAL_REPO"

# 拉取最新
git fetch --tags --quiet 2>/dev/null || true

# 列出可用版本
VERSIONS=$(git tag -l "mcp-config/v*" 2>/dev/null | sort -V)

if [ -z "$VERSIONS" ]; then
    echo "错误: 没有找到 MCP 配置快照"
    exit 1
fi

# 如果没有指定版本，显示可用版本
if [ -z "$VERSION" ]; then
    echo "可用的 MCP 配置版本:"
    echo "$VERSIONS" | while read tag; do
        # 获取 tag 信息
        date=$(git log -1 --format="%ci" "$tag" 2>/dev/null | cut -d' ' -f1)
        msg=$(git log -1 --format="%s" "$tag" 2>/dev/null)
        version=$(echo "$tag" | sed 's/mcp-config\///')
        echo "  $version - $date - $msg"
    done
    echo ""
    echo "请指定要恢复的版本，例如: restore-mcp v1"
    exit 0
fi

# 检查指定版本是否存在
TAG="mcp-config/$VERSION"
if ! git tag -l | grep -q "^$TAG$"; then
    echo "错误: 版本 $VERSION 不存在"
    echo "可用版本: $(echo "$VERSIONS" | tr '\n' ' ')"
    exit 1
fi

# Checkout 到指定版本
git checkout "$TAG" --quiet 2>/dev/null

# 检查备份文件是否存在
if [ ! -f "$MCP_DIR/mcp-servers.json" ]; then
    git checkout main --quiet 2>/dev/null
    echo "错误: 快照中没有 MCP 配置文件"
    exit 1
fi

# 恢复配置
python3 << 'PYTHON_SCRIPT'
import json
import sys
import os
import shutil
from datetime import datetime

try:
    home = os.path.expanduser("~")
    claude_json = os.path.join(home, ".claude.json")
    mcp_backup = os.path.join(home, ".claude", "skill-snapshots", "mcp-config", "mcp-servers.json")

    # 读取备份
    with open(mcp_backup, 'r', encoding='utf-8') as f:
        backup = json.load(f)

    mcp_servers = backup.get('mcpServers', {})

    if not mcp_servers:
        print('警告: 备份中没有 MCP 服务器配置')
        sys.exit(0)

    # 读取当前配置
    with open(claude_json, 'r', encoding='utf-8') as f:
        current = json.load(f)

    # 备份当前配置
    backup_path = claude_json + '.bak'
    shutil.copy(claude_json, backup_path)
    print(f'已备份当前配置到: {backup_path}')

    # 更新 mcpServers
    current['mcpServers'] = mcp_servers

    # 保存
    with open(claude_json, 'w', encoding='utf-8') as f:
        json.dump(current, f, indent=2, ensure_ascii=False)

    print('已恢复的 MCP 服务器:')
    for name, config in mcp_servers.items():
        server_type = config.get('type', 'unknown')
        print(f'  - {name} ({server_type})')

except Exception as e:
    print(f'错误: {e}', file=sys.stderr)
    sys.exit(1)
PYTHON_SCRIPT

RESULT=$?

# 切回 main 分支
git checkout main --quiet 2>/dev/null

if [ $RESULT -ne 0 ]; then
    echo "恢复失败"
    exit 1
fi

echo ""
echo "已恢复 MCP 配置到: mcp-config/$VERSION"
echo ""
echo "⚠️  请重启 Claude Code 使配置生效"
