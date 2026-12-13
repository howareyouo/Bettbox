# AGENTS.md — Bettbox fork AI 协作指南

> AI 协作者的操作基线，人类读者同样适用。改动本文件正常提交、push 到 main 即生效。

## 1. 仓库角色

| 项 | 值 |
|---|---|
| fork（origin） | `https://github.com/howareyouo/Bettbox.git` |
| upstream | `https://github.com/appshubcc/Bettbox.git`（只读，仅 `git fetch`，永不 merge） |
| 本地工作区 | `G:/bettbox`（Windows，Flutter 3.47.7 / Dart 3.13.5） |
| `main` | fork 开发主线，**唯一事实来源**，保持全平台代码 |
| `windows-only` 分支 | CI 生成产物（仅 Windows），随时 force-push 重写；本地改它无意义 |

产物**只支持 Windows（x64）**，其余平台在生成层裁掉；main 保留全平台代码以最小化 rebase 冲突面。

## 2. 裁剪架构

**生成型同步**：每次从 main 干净重建 windows-only，不维护"演化的分支"。

```
main 提交 → build_windows_only.sh（幂等）
   ├─ 以 main 为基线建干净 worktree
   ├─ 按 delete_manifest.txt 删除非 Windows 文件/目录
   ├─ 应用 patches/*.patch
   ├─ pubspec 追加 dependency_overrides（Android 实现包 → android_stubs/ 占位包）
   ├─ 文本改写 pubspec.lock，去掉 jni
   └─ commit → push windows-only
CI：flutter build windows → 发布 Release windows-only-<main SHA>
```

windows-only 与 main 严格一致（除裁剪项），不存在"忘了带过去"。上游同步只发生在 rebase main。
**无功能清单**：曾有 `own_files.txt` + `auto_export.sh`，已移除，**勿复活**。

| 文件 | 职责 |
|---|---|
| `.github/workflows/windows_only.yml` | CI：push main / 手动 → `sync`（重建）→ `build`（构建发布） |
| `windows_only/build_windows_only.sh` | 裁剪脚本 `[源 ref=main] [输出分支=windows-only-rebuild]`；退出码 `2` = 补丁失败，现场留在 `.worktrees/` |
| `windows_only/delete_manifest.txt` | 每行一个 `git rm` 目标，`#` 注释 |
| `windows_only/patches/*.patch` | `strip_iperf_scan.patch`、`strip_nodes_scan.patch` |
| `windows_only/android_stubs/` | Android 实现占位包（0.0.1，`publish_to: none`），见其 `README.md` |

Flutter 版本由 CI 从 `.github/workflows/build.yaml` pin、`.fvmrc`（兜底 pubspec）解析，rebase 时自动跟进。

### Android 依赖摘除

fork 只出 Windows 产物。`path_provider_android`、`shared_preferences_android`、`image_picker_android`、
`url_launcher_android`、`android_file_picker`，以及仅被它们用的 `flutter_plugin_android_lifecycle`，
在 Windows 上不注册也不编译，却把整条 Android 依赖悬在依赖图里。
`path_provider_android` / `shared_preferences_android` 的 Android 实现依赖 `jni`（jnigen 直连 Java）。
jni 是 ffiPlugin，Windows 垫片要链 `jvm.lib`，曾导致 v1.20.4 运行期崩溃（app_links 注册带崩，
`bettbox://` 拉不出订阅导入框）。摘除路径：实现包换占位包 → 没人再按名字依赖 jni →
jni 不进依赖图（**不再为 jni 建空壳**，已删除的三个空壳勿复活）。

- **3.55 占位包**：pub 的 `dependency_overrides` 只收版本约束，不能指向另一个包，故用
  `{path: windows_only/android_stubs/<包>}` 覆盖。占位包依赖父包的 `*_platform_interface`，
  保留 `implements:` 声明；不声明 platforms，任何平台都不注册。维护入口：
  `ANDROID_IMPL_STUBS` / `ANDROID_ONLY_STUBS`。
- **区间 pin 已废弃**：曾有 `ANDROID_STUB_PARENT_PINS`（父包/子包区间下限），被 `e07967be` 删除——
  区间挡不住解析器往上升代，已整体并入 `JNI_FREE_PINS` 精确钉死。勿复活区间表。
- **`JNI_FREE_PINS`**（`包=版本=sha256`）：精确钉死 path_provider / shared_preferences /
  `file_picker` 及其 `file_picker_platform_interface` / darwin / linux / web 与 `windows_file_picker`。
  3.6 按它文本改写 lock 并断言无 `jni`，3.7 清理 `generated_plugin*` 的 jni 行，3.8 断言 cmake 与 lock
  无 jni。上游升 file_picker 时，要选与同一代 `file_picker_platform_interface` 匹配的父包和子包一起改。
- lock 里的占位包仍是 hosted 条目，CI 的 `flutter pub get` 会纠正为 `source: path`——与 main 的 lock
  本来就会被纠正一样，不是矛盾。
- **新增 Android 专属依赖**：在 `android_stubs/` 建占位包、表里加一行。作用域错了 `pub get` 会报错，
  不会静默丢功能。新实现包又拉进 jni 时，3.8 会 fail——优先把来源包也换成占位包（仍无代码进依赖图），
  确无办法时再加 `ANDROID_ONLY_STUBS` 空壳。

### delete_manifest 分层

1. 目录级：`android/` `ios/` `linux/` `macos/` `web/`。
2. 文件级：`lib/pages/scan.dart` 等依赖移动端插件的源码。
3. 行级：main 保留、windows-only 摘除 → 手工补丁。
4. `Platform.is*` / `isAndroidTV` **永远保留**——Windows 上恒 false，删了只会扩大冲突面。

### 手工补丁

iperf 页与节点库页引用已删除的 `ScanPage`，补丁摘除 scan 引用（iperf `onScan: null`，节点库删入口）。
**main 不修改这两个文件**，这是补丁能稳定应用的前提。新增补丁的判据：main 引用了被删文件，
且无法用运行时判断 / 条件导入解决。

## 3. 流程一：日常开发与发布

1. 在 main 开发、提交，`git push origin main`。
2. CI 自动重建 windows-only → 构建 → 发布 Release `windows-only-<main SHA>`（旧 Release 不受影响）。
3. 无清单、无补丁导出，不需要登记或同步。

## 4. 流程二：合并上游（AI 自动执行，无需逐步确认）

```bash
git fetch upstream
git log --oneline main..upstream/main        # 先向用户报告上游有什么
git rebase upstream/main
git push origin main
```

- 无更新（log 空）：报告并结束，不做空 rebase。
- 普通冲突：3-way 手工解决，以 fork 功能语义为准。
- 生成文件冲突（`*.freezed.dart`、`*.g.dart`）：`git checkout --ours/--theirs` 后
  `dart run build_runner build`，**不手改生成文件**。
- push 前按 §5 检查：上游是否引用被删文件、是否重构了补丁目标。
- 上游 force-push 无影响，rebase 只看 `upstream/main` 当前指向。

## 5. 何时才动 windows_only/

| 场景 | 动作 |
|---|---|
| main/上游引用了 delete_manifest 删除的文件（如 `scan.dart`） | 优先在 main 内解决（运行时判断、条件导入）；确需摘除 → 新增手工补丁 |
| 改动了补丁目标文件（`iperf.dart`、`nodes.dart`） | main 保持不改；上游逼改 → 按新代码重做补丁 |
| 删除/重命名 delete_manifest 里的路径 | 永久移除 → 删行；只是移动 → 改路径 |
| 上游引入新的 Android 专属依赖 | 建占位包（照 README），加进 `ANDROID_IMPL_STUBS`；只有「仍被某包按名字要求」「确无办法换掉来源包」时才进 `ANDROID_ONLY_STUBS`（勿为 jni 建空壳） |
| 调整裁剪/构建/CI 脚本 | 直接改，按 §6 验证 |

## 6. 验证

**只通过 GitHub CI 验证，不在本地验证、不装工具、不下载/查询包。**
改完裁剪脚本 → commit → `git push origin main`，然后看 CI：

```bash
gh run list --workflow=windows_only.yml --limit 5
gh run view <run-id> --log-failed
```

- `sync` 失败（退出码 2）= 补丁或断言问题：看日志定位，修好 push 重跑。
- `build` 失败 = 普通 Flutter 问题，按 `build` job 日志排查。
- 不跑 `build_windows_only.sh`、`flutter pub get`、`flutter analyze`，不 curl pub API。

## 7. 故障处理

| 症状 | 处理 |
|---|---|
| `sync` 中止，日志指出补丁 | 本地 worktree 里 `git apply --3way ../windows_only/patches/xxx.patch` 辅助重做 → 更新补丁 → push |
| 缓存带回复旧依赖 / `LNK1181` `jvm.lib` | 删 `flutter-*` 构建缓存重跑；缓存只放 `build/windows`（绝不缓存 `.dart_tool`），build 前强制 `flutter pub get` |
| `sync` 日志说 lock 仍含 `jni`（症状：盒子能开但 `bettbox://` 不弹导入框） | 有包重新依赖 jni：多半是列表外的 `*_android` 实现包或 `jni`/`jni_flutter` 空壳残留；查 `git ls-files windows_only/android_stubs`，把来源包加进占位表，勿给 jni 建空壳 |
| `Prepare Flutter deps` 出现 `+ jni` 或 `xxx_android 2.x (was 旧版)` | 同上，从 CI 日志里看是哪个包拉进来的，改占位包；不要靠 `JNI_FREE_PINS` 加 pin 兜（pin 压不住 Android 实现的约束窗口） |
| `saveFile has fewer named arguments than ...` / `super constructor has no corresponding named parameter` | file_picker 联邦子包跨代：`JNI_FREE_PINS` 里的 `file_picker` 与 darwin/linux/web/windows 子包必须选 interface 约束吻合的同一代（区间下限挡不住，解析器会往上升代），改表，push |
| `unable to find directory entry in pubspec.yaml: assets/data` | `assets/data/` 在 `.gitignore` 里，由 `setup.dart` 下载；workflow 的 `Ensure downloaded assets` 已兜底 |
| `.worktrees/` 残留 | `git worktree remove --force .worktrees/<名> && git worktree prune` |

## 8. 硬性规则

- **验证只走 GitHub CI**：不在本地跑裁剪脚本、装/找 Flutter、`flutter pub get`/`analyze`、查 pub API。
- fork 不要 Android：新插件带 Android 实现 → 占位包，不把 Android 依赖留在依赖图里；jni 已整体移除，勿复活空壳。
- 功能代码只在 main 上改；windows-only 是生成物。
- `windows_only/patches/*.patch` 手工维护：目标文件在 main 必须保持未改，改了就同步重做补丁。
- 删文件/目录 → `delete_manifest.txt` 加行；行级摘除 → 手工补丁；运行时判断不删。
- l10n key 只追加，不改写上游已有文案。
- 新功能尽量独立成文件，少改上游已有文件。
