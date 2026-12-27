# 本项目独有修改与上游同步

本仓库 fork 自 `appshubcc/Bettbox`（`upstream`），远端为 `howareyouo/Bettbox`（`origin`）。
不再手工维护 `.patch` 补丁文件，改用 **「少量自包含功能提交 + 独立生成文件尾提交 + `git rerere` + 自动脚本」** 同步上游。

## 提交结构（`upstream/main..HEAD`）

分支上固定保持 **6 个纯源码功能提交 + 1 个 `[regen]` 生成文件尾提交**（顺序固定）：

1. `Add standalone Windows CI workflow with caching`
   - 仓库维护基础：`AGENTS.md`、`patches/README.md`、`patches/apply.sh`、`.gitignore` 及同步/提交约定。
   - `.github/workflows/build-windows.yaml`：只构建 Windows `amd64`（安装包 + 便携 zip），上传 artifact `Bettbox-windows-amd64`，含 Rust/pub/cargo 缓存优化；`concurrency` 同组新构建自动取消旧构建，同时只跑一个。
2. `Add global override script toggle`
   - `ScriptProps` 新增 `globalId`（全局脚本）与常量 `scriptDisabledId = '.none'`。
   - 解析规则（`lib/models/config.dart` `scriptOf` / `hasScript`）：托管或带 `bundle.scriptKey` 的配置不用脚本；`scriptId == '.none'` 不用；指定了 `scriptId` 只用对应脚本；普通配置 `scriptId == null` 用全局脚本；bundle 配置 `scriptId == null` 不用全局脚本。
   - 脚本页卡片加全局开关和「全局」标签；按配置指定脚本下拉增加「全局 · xxx」「无」。
   - 联动：`providers/config.dart`、`providers/state.dart`（`currentProfileScript`）、`state/global_params.dart`、`views/profiles/scripts.dart`、`arb/intl_*.arb`（`enableGlobal` / `disableGlobal`）。
3. `Speed up profile switch and limit connection flush to Android`
   - `controller.dart`：切换配置时 `closeConnections` / `flushFakeIP` / `flushDnsCache` 仅在 Android 执行。
   - `state/global_scripts.dart`：脚本缓存 key 纳入 providers 目录内文件的 mtime/size。
4. `Show Profiles actions in app bar and align card context menus`
   - `profiles.dart`：去掉 more 菜单，右上角直接显示同步/排序/编辑按钮（此处仍保留配置排序弹窗 `_handleSort`，直接拖拽在下一个提交接管）。
   - `profile_item.dart`、`widgets/popup.dart`：菜单右缘对齐按钮（`alignRight`），修复嵌套 Navigator 坐标偏移和 `viewPadding` 重复偏移。
5. `Add direct card drag reordering to Profiles and Home edit grid`
   - 新增 `lib/widgets/reorderable_drag.dart`（`ReorderDraggable`、`ReorderDragTarget`、`ReorderMoveThrottle`、`FlipTile`、拖拽阈值/占位虚线框/首次浮层尺寸/`DeferPointer` 悬浮层闭环）。
   - 改造 `widgets/editable_grid.dart` 使用上述组件；`profiles.dart` 支持桌面端直接拖拽排序并移除配置排序弹窗入口。
6. `Add per-node download Speed Test, live speed display and speed sort`
   - 新增 `lib/common/proxy_speed_test.dart`；`SpeedTestCoordinator` 在 `views/proxies/common.dart`（与 `DelayTestCoordinator` 互斥），`isNonTestableProxy` 与 `validProxySpeed` 供卡片/排序复用。
   - 代理卡片显示实时下载速度/测速结果（`ProxySpeedText`）、测速按钮背景进度（`tab.dart`）、`DelayAnimation` 动画、组头测速按钮、按速度排序（`ProxiesSortType.speed`）及对应 arb 文案；卡片右下角悬停标签居中且左右文案垂直对齐。
   - 测试：`test/common/proxy_speed_test_test.dart`、`test/views/proxies/speed_test_coordinator_test.dart`、`test/providers/proxies_state_test.dart`。
7. `chore: regenerate models and l10n [regen]`（**唯一的生成文件提交，放最末尾**）
   - 只含 `lib/models/generated/`、`lib/providers/generated/`、`lib/l10n/`。
   - 前 6 个功能提交不含任何机器生成文件，rebase 时不会因 `freezed` / `l10n` 冲突停下。

## 同步上游（一键）

```bash
bash patches/apply.sh
```

脚本会自动完成：

1. 开启 `rerere`（记住冲突解法，下次相同冲突自动解决），并检查工作区干净。
2. `git fetch upstream`，创建本地备份分支 `backup/pre-sync-<时间戳>`。
3. 通过 `GIT_SEQUENCE_EDITOR` 从 rebase todo 列表中直接剔除所有带 `[regen]` 的提交行，再执行 `git rebase upstream/main`，只重放 6 个纯源码功能提交：
   - 遇到源码冲突：停下并列出冲突文件；手动解决后 `git add <文件>`（不要 commit），**再次运行 `bash patches/apply.sh`** 即可继续。
4. rebase 完成后自动执行 `flutter pub get`、`dart run build_runner build`、`dart run intl_utils:generate`，还原 3 个生成目录以外的所有 tracked 文件改动（如 `pub get` 改的平台插件注册文件），最后更新或新建唯一的 `[regen]` 尾提交。

## 日常修改功能后如何保持这个结构

- 改 bug 或调 UI 时正常提交即可；下次同步前如果本地小提交变多（超过 ~10 个或同一文件反复改），把它们 squash 回对应的 6 个功能提交，并保证生成文件只出现在末尾 `[regen]` 提交。
- 修改了 `models/`（freezed）或 `providers/`（riverpod）注解或 `arb/` 文案后，运行：
  ```bash
  flutter pub get
  dart run build_runner build
  dart run intl_utils:generate
  git add lib/models/generated lib/providers/generated lib/l10n
  git commit --amend --no-edit   # 若当前 HEAD 就是 [regen] 提交
  ```
  若 HEAD 不是 `[regen]` 提交，单独提交为 `chore: regenerate models and l10n [regen]` 放在最末尾即可（`apply.sh` 会识别并自动重建它）。
- 本地跑 `flutter test` 前确保已执行过上面的生成命令（CI 的 `build-windows.yaml` 也会自动跑 `build_runner build`）。

## 验证与发布

同步完成后确认：

```bash
git log --oneline upstream/main..HEAD   # 应为 6 个功能提交 + 至多 1 个 [regen] 提交
git status --short                      # 干净
flutter test                            # 可选但推荐
```

推送（历史重写后需要 `--force-with-lease`）并构建本机版本：

```bash
git push origin main --force-with-lease
gh workflow run build-windows.yaml --ref main
```

本机覆盖安装流程见根目录 `AGENTS.md`「构建与发布（Windows）」。
