#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

if [ -d /g/.devtools/flutter/bin ]; then
  export PATH="/g/.devtools/flutter/bin:$PATH"
fi

git config rerere.enabled true
git config rerere.autoupdate true

rebase_in_progress() {
  [ -d .git/rebase-merge ] || [ -d .git/rebase-apply ]
}

regenerate() {
  echo ">>> 重新生成 freezed/riverpod 与 l10n..."
  flutter pub get
  dart run build_runner build
  dart run intl_utils:generate

  # 生成目录以外的 tracked 改动（如 pub get 改的平台插件注册文件）一律还原
  local modified f
  modified=$(git diff --name-only)
  while IFS= read -r f; do
    [ -z "$f" ] && continue
    case "$f" in
      lib/models/generated/*|lib/providers/generated/*|lib/l10n/*) ;;
      *) git checkout -- "$f" ;;
    esac
  done <<< "$modified"

  git add lib/models/generated lib/providers/generated lib/l10n
  if ! git diff --cached --quiet; then
    if git log -1 --format=%s | grep -q '\[regen\]'; then
      GIT_EDITOR=true git commit --amend --no-edit -q
    else
      git commit -q -m "chore: regenerate models and l10n [regen]"
    fi
    echo ">>> 已更新末尾 [regen] 提交。"
  else
    if git log -1 --format=%s | grep -q '\[regen\]'; then
      GIT_EDITOR=true git reset --hard HEAD~1 -q
      echo ">>> 生成产物与上游一致，已移除多余的 [regen] 提交。"
    else
      echo ">>> 生成产物与上游一致，无需新增 [regen] 提交。"
    fi
  fi
}

if rebase_in_progress; then
  echo ">>> 检测到进行中的 rebase，继续处理..."
elif ! git diff --quiet || ! git diff --cached --quiet; then
  echo "错误：工作区或暂存区有未提交改动，请先提交或 stash。" >&2
  exit 1
else
  git fetch upstream
  backup="backup/pre-sync-$(date +%Y%m%d-%H%M%S)"
  git branch "$backup" HEAD
  echo ">>> 已创建本地备份分支：$backup"
  if ! GIT_SEQUENCE_EDITOR="sed -i -E '/^(pick|p|reword|r|edit|e|squash|s|fixup|f) .*\\[regen\\]/d'" \
    git rebase --no-autostash upstream/main; then
    if ! rebase_in_progress; then
      echo "错误：git rebase 未能启动或异常终止（非源码冲突），未执行重生成。请检查上方 git 报错。" >&2
      exit 1
    fi
  fi
fi

while rebase_in_progress; do
  unmerged=$(git diff --name-only --diff-filter=U)
  if [ -z "$unmerged" ]; then
    GIT_EDITOR=true git rebase --continue || true
    continue
  fi

  cat >&2 <<EOF
变基停在源码冲突，涉及文件：
$unmerged

处理方式：
1. 手动编辑上述文件解决冲突（rerere 已开启，历史解法会自动套用）。
2. 执行 git add <已解决的文件>（不要执行 git commit）。
3. 再次运行 bash patches/apply.sh 继续。
放弃本次同步：git rebase --abort && git reset --hard <上方打印的 backup/pre-sync-... 分支>
EOF
  exit 1
done

regenerate

echo ""
echo "同步完成。当前相对 upstream/main 的本地提交："
git log --oneline upstream/main..HEAD
if ! git diff --quiet || ! git diff --cached --quiet; then
  echo "提示：存在未提交改动：" >&2
  git status --short >&2
fi
