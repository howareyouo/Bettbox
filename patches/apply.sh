#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

git fetch upstream

if git rebase upstream/main; then
  echo "本地修改已变基到最新的 upstream/main。"
else
  cat <<'EOF'
变基存在冲突：
- 源码冲突：手动解决后执行 git add <file> && git rebase --continue
- 生成文件冲突：可先采用上游版本，解决源码后执行：
    flutter pub get
    dart run build_runner build
    dart run intl_utils:generate
  然后 git add <file> && git rebase --continue
- 放弃：git rebase --abort
也可以改用补丁文件重新应用：见 patches/README.md 的“方式 B”。
EOF
  exit 1
fi
