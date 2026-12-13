#!/usr/bin/env bash
# ============================================================================
# build_windows_only.sh — 从 fork main 重新生成 windows-only 分支
#
# 设计（"生成型"同步，无长期分叉历史）：
#   1. 以 main（或指定 ref）为起点新建 worktree（干净基线，零历史包袱）
#   2. 按 windows_only/delete_manifest.txt 删除非 Windows 平台目录/文件
#   3. 应用 windows_only/patches/*.patch（手工裁剪补丁，如引用摘除）
#   3.5 pubspec 追加 dependency_overrides 摘除 Android 专属 jni 依赖链
#   3.55 Android 平台实现包覆盖为本地占位包（android_stubs/），依赖图无 Android 实现
#   3.6 同步 pubspec.lock（摘除 jni 条目，3.5 必须配套 3.6）
#   3.7 摘除生成文件（generated_plugin*）里的 jni 插件行
#   3.8 兜底断言：插件列表/lock 无 jni，Android 实现条目指向占位包
#   4. 提交并记录源 SHA（.source-sha），供 CI 对比自上次构建以来 main 是否变化
#   5. 新分支保存在 worktree 仓库中，CI 负责 push 到 windows-only
#
# 用法:
#   windows_only/build_windows_only.sh [源 ref] [输出分支名]
#     源 ref      默认 main（fork 主线；须已存在于本地 refs）
#     输出分支名   默认 windows-only-rebuild
# 退出码: 0 成功；非 0 失败（保留现场供排查）
# ============================================================================
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SOURCE_REF="${1:-main}"
OUT_BRANCH="${2:-windows-only-rebuild}"
WT_DIR="$REPO_ROOT/.worktrees/$OUT_BRANCH"
PATCH_DIR="$REPO_ROOT/windows_only/patches"
MANIFEST="$REPO_ROOT/windows_only/delete_manifest.txt"

cd "$REPO_ROOT"

# --- 0. 前置校验 ---
if ! git rev-parse --verify --quiet "$SOURCE_REF^{commit}" >/dev/null; then
  echo "ERROR: ref '$SOURCE_REF' 不存在" >&2
  exit 1
fi
SOURCE_SHA=$(git rev-parse "$SOURCE_REF")
if [ ! -f "$MANIFEST" ]; then
  echo "ERROR: 缺失清单 $MANIFEST" >&2
  exit 1
fi

# --- 1. 清理旧 worktree / 旧分支，重建干净基线 ---
if [ -e "$WT_DIR/.git" ] || [ -d "$WT_DIR" ]; then
  git worktree remove --force "$WT_DIR" >/dev/null 2>&1 || true
  rm -rf "$WT_DIR"
fi
git branch -D "$OUT_BRANCH" >/dev/null 2>&1 || true
git worktree add --quiet "$WT_DIR" "$SOURCE_REF" -b "$OUT_BRANCH"
cd "$WT_DIR"

echo "==> 基线: $SOURCE_REF ($SOURCE_SHA)"

# --- 2. 按清单删除非 Windows 文件/目录 ---
DELETED=0
while IFS= read -r line || [ -n "$line" ]; do
  # 兼容 CRLF 检出：Windows autocrlf 会让清单带尾 \r，剥掉再解析
  line="${line%$'\r'}"
  # 跳过空行与注释
  case "$line" in
    ""|\#*) continue ;;
  esac
  if git rm --quiet --ignore-unmatch -r -- "$line" 2>/dev/null; then
    DELETED=$((DELETED + 1))
    echo "    del  $line"
  else
    echo "    warn $line (不存在，跳过)"
  fi
done < "$MANIFEST"
echo "==> 删除 $DELETED 项"

# --- 3. 应用手工裁剪补丁（先整体校验，任一失败即中止并保留现场） ---
for p in "$PATCH_DIR"/*.patch; do
  [ -f "$p" ] || continue
  if ! git apply --check "$p" 2>"$WT_DIR/.apply.err"; then
    echo "ERROR: 补丁无法应用: $(basename "$p")" >&2
    cat "$WT_DIR/.apply.err" >&2
    echo "现场保留在 $WT_DIR；请更新补丁后重试。提示：git apply --3way 可辅助合并。" >&2
    exit 2
  fi
done
for p in "$PATCH_DIR"/*.patch; do
  [ -f "$p" ] || continue
  git apply --quiet "$p"
  echo "    appl $(basename "$p")"
done

# --- 3.5 摘除 Android 专属 jni 依赖链（Windows 构建不需要，链接期不再要 JDK） ---
# 已知会把 jni（jnigen 直连方案）拉进依赖图的 Android 实现包 → 最后一个无 jni
# 依赖的版本，连同该版本在 pub 上的 sha256（lock 条目改写要用）。它们的 Windows
# 垫片在构建期链接 jvm.lib（仅 JDK 提供），Windows 端却从不调用；压回旧版本即可
# 整条摘除，CI 从此不需要 JDK。
#
# 新增条目的判据：pub 上某包某个版本起 `dependencies` 出现 jni。列在这里的包必须
# 仍在父包约束内（否则 pub 解析直接失败，脚本会因 set -e 中止）。
#
# 2026-12 修正（导入订阅拉拉起不来）：原先只钉 android 包不够。父包
# `shared_preferences ^2.5.5` / `path_provider ^2.1.6` 的 SDK 下限（>=3.44 /
# >=3.38）都已越过目标 android 版本的 release 下限，而 android 新版本自身又要求
# 更新的 SDK——于是就算把 android 包 override 到 2.4.28，解析器照样会选 2.5.5。
# 实测（dart pub get，Flutter 3.47.9）：只钉 android 包 → lock 里仍是 jni 1.2.1。
# 可行组合（同样在 3.47.9 上验证过，jni 条目为 0，改写结果与真实解析逐字节一致）：
#   父包也钉到“其 android 约束 ∩ 目标 android 版本环境”的版本：
#     shared_preferences 2.3.5（android ^2.3.4 → 2.4.x，均无 jni）
#     path_provider       2.1.6（android ^2.2.5 → 2.2.x，均无 jni）
#   再钉 android 包到该窗口内的最后一个无 jni 版本（2.4.23 / 2.2.19）。
# 2026-12 后续：3.55 改为把 *_android 包整体覆盖成本地占位包，android 两行 pin
# 已移除；父包 pin 保留，缩窄其 android 约束窗口，只是兜底。
# path_provider 2.1.6 本身就是 main 的版本，这里显式列出只为让 lock 的
# dependency 标记变成 direct overridden，与真实解析保持一致。
# 父包版本须与本 fork 直接依赖的 API 兼容（2.3.5 与 2.5.6 的 lib/ 逐字节一致）。
# 格式与 JNI_FREE_PINS 相同（“父包=版本=sha256”），3.6 一并改写。父包版本必须钉死：
# 区间约束挡不住（低版本的 android 窗口会被环境下限排除）。
# file_picker：android_file_picker 换占位包后，父包不再把 file_picker_platform_interface
# 卡在 main 的 4.3.0，解析器升到 4.5.0，而 lock 里其余子包仍旧代 → 编译期
# `FilePickerXxx.saveFile has fewer named arguments than ... saveFile`。file_picker
# 联邦子包一代一个 API 面（Options 字段随 interface 大版本增减），所以父包与全部子包
# 必须一起钉死：父包 13.4.0（^13.4.0 会解析到 13.6.x，子包被 pulled 到 13.6 代），
# interface 回 main 的 4.3.0，darwin/linux/windows/web 子包各自钉在其约束 interface
# ≤4.3 的最后一个发布上——只写 `^2.x.0` 下限会被解析到要求 4.5.0 的 2.7.0/2.2.0，
# 与钉回的 4.3.0 冲突后按父包约束解析成 13.4 代不兼容的版本。
JNI_FREE_PINS='
path_provider=2.1.6=a7f4874f987173da295a61c181b8ee71dab59b332a486b391babf26a1b884825
shared_preferences=2.3.5=a752ce92ea7540fc35a0d19722816e04d0e72828a4200e83a98cf1a1eb524c9a
file_picker=13.4.0=c3780977700b8962c3b9b6a9aa4e2c988956893d70d4a4fa2d7adf4ec9b9eaee
file_picker_platform_interface=4.3.0=a2ef71c4628f92a4471d424576e3bf7042b40a2683c9f9a0e3033a7fc7f7763c
file_picker_darwin=2.4.2=daeb0219f6279c73eb9c63ae9a566beef04ae13d59b8feba0be2a7f3b258d3d4
file_picker_linux=2.0.4=9215ee8c672508cdd9a325202669f849e1baac883658626b3abed5d7777e6a4b
file_picker_web=4.2.1=50749a6da2984fc29609e102ad4d80fd1d07e6895150f8e4922086167d9d45d8
windows_file_picker=2.0.2=cd1be37ada0abcfaa55bddb7410e8515844e35cd77669c35d9a28a15722299d8
'
resolve_override_pins() {
  echo "$JNI_FREE_PINS" | sed '/^$/d'
}

# dependency_overrides 段里是否已有 `  <pkg>:` 键。只查段内——`grep "^  $pkg:"`
# 会命中 dependencies 段的 `^  path_provider: ^2.1.6`，把父包覆盖静默跳过。
override_has() {
  awk -v k="  $1:" '
    /^dependency_overrides:/ { f = 1; next }
    f && /^[^ #]/           { f = 0 }
    f && $0 == k            { found = 1 }
    END { exit !found }' pubspec.yaml
}

# 往 pubspec.yaml 注入 dependency_overrides（脚本侧追加而非补丁：上游 pubspec
# 变动不会弄断）。已存在的 override 键跳过并警告，避免产生重复 YAML 键。
# 本函数还就地改写 dev_dependencies 里的 flutter_rust_bridge：上游用 any，
# 套了 dependency_overrides 后必须收敛成 overrides 里的精确版本。
#
# 注：*_android 包自 3.55 起被覆盖成本地占位包，恒不含 jni；这里只钉父包，保持
# 上游约束窗口宽度不变即可（覆盖值必须在父包约束内才有意义）。
inject_overrides() {
  local pins yaml_block=""
  pins=$(resolve_override_pins)
  while IFS='=' read -r pkg ver _hash; do
    [ -n "$pkg" ] || continue
    if override_has "$pkg"; then
      echo "    warn pubspec 已在 overrides 中含 $pkg，跳过注入" >&2
      continue
    fi
    yaml_block="${yaml_block}  ${pkg}: ${ver}
"
    echo "    overr $pkg -> $ver"
  done <<< "$pins"

  [ -n "$yaml_block" ] || return 0
  export OVR_BLOCK="$yaml_block"
  if grep -q '^dependency_overrides:' pubspec.yaml; then
    # 已有 overrides 段（如上游的 flutter_rust_bridge）：插到段头之后，
    # 不能再追加一个 dependency_overrides 键（重复键是非法 YAML）
    awk '
      !done && /^dependency_overrides:/ { print; printf "%s", ENVIRON["OVR_BLOCK"]; done=1; next }
      { print }
    ' pubspec.yaml > pubspec.yaml.tmp && mv pubspec.yaml.tmp pubspec.yaml
  else
    {
      printf '\n# windows-only：以下包 >=某版本 起引入 jni 依赖链（仅 Android 运行时\n'
      printf '# 需要），Windows 构建用不到其 jvm.lib 垫片，摘除后 CI 不再依赖 JDK。\n'
      printf 'dependency_overrides:\n%s' "$yaml_block"
    } >> pubspec.yaml
  fi

  # dev_dependencies 里声明的包不能用 `any`（会被 overrides 改写成裸版本，而 a
  # 本身不是合法约束）。上游 pubspec 对此有专门注释，故按行改写而不是追加第二份声明。
  local ovr_pkg ovr_ver
  while IFS='=' read -r ovr_pkg ovr_ver; do
    [ -n "$ovr_pkg" ] || continue
    if grep -q "^  ${ovr_pkg}: any$" pubspec.yaml; then
      sed -i "s/^  ${ovr_pkg}: any\$/  ${ovr_pkg}: ${ovr_ver}/" pubspec.yaml
      echo "    pin  dev_dependencies $ovr_pkg -> $ovr_ver"
    fi
  done <<< "$(resolve_override_pins)"
}

echo "==> 摘除 jni 依赖链（dependency_overrides）"
inject_overrides

# --- 3.55 摘除 Android 平台实现包 ---
# fork 只出 Windows 产物，Android 平台实现包（MethodChannel 垫片、AppCompat 资源、
# android_file_picker 等）在 Windows 构建里不注册、不参与编译，却把整条 Android
# 侧依赖（image_picker_android → flutter_plugin_android_lifecycle，以及历史上把
# jni 拉进依赖图的 path_provider_android / shared_preferences_android）悬在依赖
# 图里。pub 的 override 只收版本约束，不能改成“包名”，故用 windows_only/
# android_stubs/ 下的 0.0.1 本地占位包（声明 publish_to: none，只依赖父包的
# platform_interface）顶替：平台接口不变，实现不再进依赖图。新增联邦插件的 Android
# 实现 → 照 stubs/README.md 建一个占位包，并在下表加一行。
ANDROID_IMPL_STUBS='
path_provider_android
shared_preferences_android
image_picker_android
url_launcher_android
android_file_picker
'
# 仅被 Android 实现包使用的传递依赖：父包约束要求它存在，但 fork 里没有也不需要
# 真实实现，同上用占位包顶替。jni / jni_flutter / jni_util 不在此列——path_provider
# 与 shared_preferences 的 Android 实现占位包都不依赖它们，依赖图里已没有任何包
# 需要它们，故连同 windows_only/android_stubs/jni* 一并删除（勿再登记进来：这里
# 只收“仍被某个包按名字依赖”的包，否则就是无意义的空壳）。
ANDROID_ONLY_STUBS='
flutter_plugin_android_lifecycle
'
echo "==> 摘除 Android 平台实现包（dependency_overrides -> android_stubs）"
override_to() { # $1=包名 $2=override 值
  if override_has "$1"; then
    echo "    warn pubspec 已在 overrides 中含 $1，跳过" >&2
    return 0
  fi
  export OVR_KEY="$1" OVR_VAL="$2"
  if grep -q '^dependency_overrides:' pubspec.yaml; then
    awk '!done && /^dependency_overrides:/ { print; print "  " ENVIRON["OVR_KEY"] ": " ENVIRON["OVR_VAL"]; done=1; next } { print }' \
      pubspec.yaml > pubspec.yaml.tmp && mv pubspec.yaml.tmp pubspec.yaml
  else
    printf '\ndependency_overrides:\n  %s: %s\n' "$1" "$2" >> pubspec.yaml
  fi
  echo "    overr $1 -> $2"
}
while read -r pkg; do
  [ -n "$pkg" ] || continue
  if [ ! -f "windows_only/android_stubs/$pkg/pubspec.yaml" ]; then
    echo "ERROR: 缺少占位包 windows_only/android_stubs/$pkg" >&2
    exit 2
  fi
  override_to "$pkg" "{path: windows_only/android_stubs/$pkg}"
done <<< "$ANDROID_IMPL_STUBS"
while read -r pkg; do
  [ -n "$pkg" ] || continue
  override_to "$pkg" "{path: windows_only/android_stubs/$pkg}"
done <<< "$ANDROID_ONLY_STUBS"
# 占位包会放松父包的约束：android_file_picker ^2.4.0 原本把 file_picker 卡在
# 13.4.x（子包同代发布），换成 0.0.1 占位包后解析器会升到 13.6.x，而其余子包
# （file_picker_platform_interface 等）仍停在 main 的旧版本 → 编译期
# `FilePickerXxx.saveFile has fewer named arguments than ... saveFile`。
# file_picker 及其子包不再靠区间约束压代（区间挡不住解析器往上升代，曾解析到
# 要求 interface 4.5.0 的 2.7.0/2.2.0），已连同 interface 4.3.0 一起整体挪进
# JNI_FREE_PINS 精确钉死。若以后别的占位包也放松了父包，再按需加回这张表。

# --- 3.6 同步 pubspec.lock，与 3.5 注入的 override 保持一致 ---
# 只改 pubspec.yaml 不够：lock 仍是 main 的解析结果（含 jni 与被压版本的上游），
# 提交上去与本分支的 override 自相矛盾。CI 的 flutter pub get 会在临时工作区里
# 纠正它，但纠正结果不会回到分支上，于是每次重建都带着旧 lock 重新开始，一旦
# 缓存状态不同就退回链接 jvm.lib → LNK1181。
#
# 这里用文本替换而非 `flutter pub get`：sync job 跑在 ubuntu-latest 上，没有装
# Flutter。改写是安全的——每个 pin 的版本与 sha256 都写在 JNI_FREE_PINS 里，只需
# 替换 version / sha256 与 dependency 标记。3.55 已把 *_android 包覆盖成本地占位
# 包（source: path），jni 不再有上游；这里只钉父包（direct main → 被 overrides
# 改写后变为 direct overridden）。万一 lock 仍残留 jni 条目（上游直接依赖 jni），
# 整条删掉，由 3.8 与真实解析的 `dart pub get` 兜底。
echo "==> 同步 pubspec.lock（摘除 jni 条目，套用 override 版本）"
# pins 通过 ENVIRON 传（带换行，awk -v 会转义）；每条 "包=版本=sha256"
export PIN_LINES="$(resolve_override_pins)"
awk '
  BEGIN {
    n = split(ENVIRON["PIN_LINES"], arr, "\n")
    for (i = 1; i <= n; i++) {
      if (arr[i] == "") continue
      split(arr[i], f, "=")
      pin_ver[f[1]] = f[2]
      pin_sha[f[1]] = f[3]
    }
  }
  # 条目起始行：先判 jni（整条丢弃，3.55 之后不应出现），否则记录当前包名
  /^  [a-z0-9_]+:$/ {
    pkg = $0
    sub(/^  /, "", pkg); sub(/:$/, "", pkg)
    cur = pkg
    if (pkg ~ /^jni(_flutter|_util)?$/) { in_jni = 1; next }
    in_jni = 0
    print
    next
  }
  # 条目内的行：jni 块整体丢弃
  in_jni { next }
  # pins 内的条目：改 dependency 标记、sha256 与 version
  cur in pin_ver && /^    dependency:/ { print "    dependency: \"direct overridden\""; next }
  cur in pin_ver && /^      sha256:/   { print "      sha256: \"" pin_sha[cur] "\""; next }
  cur in pin_ver && /^    version:/    { print "    version: \"" pin_ver[cur] "\""; next }
  { print }
' pubspec.lock > pubspec.lock.tmp && mv pubspec.lock.tmp pubspec.lock

# 断言：lock 里不能有任何 jni 条目，且每个 pin 的版本与 sha256 都已落到目标值
if grep -q '^  jni' pubspec.lock; then
  echo "ERROR: pubspec.lock 仍含 jni 条目，jvm.lib 链接问题会复现" >&2
  grep -A4 '^  jni' pubspec.lock >&2
  echo "现场保留在 $WT_DIR" >&2
  exit 2
fi
while IFS='=' read -r pkg want want_sha; do
  [ -n "$pkg" ] || continue
  entry=$(sed -n "/^  ${pkg}:/,/^  [^ ]/p" pubspec.lock)
  got=$(echo "$entry" | sed -n 's/.*version: "\(.*\)"/\1/p')
  got_sha=$(echo "$entry" | sed -n 's/.*sha256: "\(.*\)"/\1/p')
  if [ "$got" != "$want" ] || [ "$got_sha" != "$want_sha" ]; then
    echo "ERROR: pubspec.lock 的 $pkg 为 $got/$got_sha，期望 $want/$want_sha" >&2
    echo "现场保留在 $WT_DIR" >&2
    exit 2
  fi
  echo "    lock $pkg=$got"
done <<< "$PIN_LINES"
echo "    lock 已无 jni 条目"

# --- 3.7 摘除生成文件里的 jni FFI 插件 ---
# main 的 windows/flutter/generated_plugins.cmake 是按 main 的 lock（含 jni）
# 生成的，被原样带进本分支就与 override 自相矛盾。CI 的 pub get 会重写它，但
# 不该依赖下游兜底：留着的文件会让 "分支上的依赖图" 说谎，排查时误导人。
# cpp/c/h 是同一批生成物，一并扫。
GEN_FILES=$(git ls-files 'windows/flutter/generated_plugin*')
if [ -n "$GEN_FILES" ]; then
  # shellcheck disable=SC2086
  sed -i '/^  jni$/d' $GEN_FILES
  changed=$(git diff --name-only -- windows/flutter)
  if [ -n "$changed" ]; then
    echo "==> 生成文件摘除 jni 插件: $(echo "$changed" | tr '\n' ' ')"
  fi
fi

# --- 3.8 兜底：jni 不得再出现在 Windows FFI 插件列表 / lock 中 ---
# jni 是 ffiPlugin，windows/CMakeLists.txt 用 add_subdirectory 把它编进
# bettbox.exe（不产出独立 dll）；jni_flutter 的 registerWith 在起 app 时就会
# 碰到它。链接期过了也可能在运行期炸——v1.20.4 安装包即是如此：exe 里没有
# dartjni，插件注册被带崩，浏览器拉起 bettbox:// 后进程起来却弹不出订阅导入框。
# 宁可在此停住，也不要发布"能启动、插件坏掉"的包。
if grep -qx '  jni' windows/flutter/generated_plugins.cmake 2>/dev/null; then
  echo "ERROR: generated_plugins.cmake 仍登记 jni FFI 插件" >&2
  echo "现场保留在 $WT_DIR" >&2
  exit 2
fi
if grep -q '^  jni' pubspec.lock; then
  echo "ERROR: pubspec.lock 仍含 jni 条目（3.6 之后不应出现）" >&2
  echo "现场保留在 $WT_DIR" >&2
  exit 2
fi
echo "    Windows 插件列表无 jni"

# --- 4. 记录源 SHA 并提交 ---
echo "$SOURCE_SHA" > .source-sha
git add -A
# main 的 .gitignore 有 `.*` 规则，点文件需强制 add 才能进提交
git add -f .source-sha

SOURCE_LOG=$(git log --oneline "$SOURCE_REF" -5 2>/dev/null | sed 's/^/    /')
GIT_AUTHOR_NAME="${GIT_AUTHOR_NAME:-windows-only bot}" \
GIT_AUTHOR_EMAIL="${GIT_AUTHOR_EMAIL:-windows-only-bot@users.noreply.github.com}" \
GIT_COMMITTER_NAME="${GIT_COMMITTER_NAME:-windows-only bot}" \
GIT_COMMITTER_EMAIL="${GIT_COMMITTER_EMAIL:-windows-only-bot@users.noreply.github.com}" \
git commit --quiet -m "windows-only: rebuild from main $SOURCE_SHA" -m "Based on $SOURCE_REF:

$SOURCE_LOG"

echo "==> 完成: 分支 $OUT_BRANCH @ $(git rev-parse HEAD)"
echo "SOURCE_SHA=$SOURCE_SHA"
