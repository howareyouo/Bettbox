# 本项目独有修改与补丁

本仓库 fork 自 `appshubcc/Bettbox`（`upstream`），当前独有修改只有以下两个本地提交，均基于上游基线 `2bc11e95`（Optimize TUN/UDP data path and protocol performance）。

| 提交 | 内容 | 补丁文件 |
| --- | --- | --- |
| `c203c9e7` | 全局覆写脚本开关 + 仅构建 Windows 的 workflow | `0001-Add-global-override-script-toggle-and-Windows-build-.patch` |
| `70cea859` | Profiles 页面右上角操作按钮直接显示 | `0002-Show-profiles-page-actions-directly-in-app-bar.patch` |

## 修改说明

### 1. 全局覆写脚本（override script）

- `ScriptProps` 新增 `globalId`（全局脚本），新增常量 `scriptDisabledId = '.none'` 表示单个配置显式退出全局脚本。
- 脚本解析规则（`lib/models/config.dart` 的 `ScriptPropsExt.scriptOf` / `hasScript`）：
  - 托管配置、带 `bundle.scriptKey` 的配置：不使用脚本；
  - `profile.scriptId == '.none'`：不使用脚本；
  - `profile.scriptId` 有值：只使用对应脚本（找不到也不回退全局）；
  - 普通配置且 `scriptId == null`：使用全局脚本；
  - bundle 配置且 `scriptId == null`：不使用全局脚本。
- 脚本页（`lib/views/profiles/scripts.dart`）：每张脚本卡片右侧增加全局开关和「全局」标签；配置的「按配置指定脚本」下拉增加「全局 · xxx」与「无」选项。
- 相关联动：`lib/state/global_params.dart`、`lib/providers/state.dart`、`lib/providers/config.dart`。
- 本地化：`arb/intl_*.arb` 新增 `enableGlobal` / `disableGlobal`，并生成 `lib/l10n/` 对应文件。
- 生成文件：`lib/models/generated/config.freezed.dart`、`lib/models/generated/config.g.dart`、`lib/providers/generated/config.g.dart`、`lib/providers/generated/state.g.dart`。

### 2. Profiles 页面右上角操作

- `lib/views/profiles/profiles.dart`：去掉右上角 `more` 菜单，把里面的按钮直接放到右上角操作栏：
  - 配置页：同步全部、排序；
  - 节点页：排序、编辑（多选）。

### 3. 仅 Windows 构建 workflow

- 新增 `.github/workflows/build-windows.yaml`，只跑 `windows-2022` 单个 `amd64` 任务，产出安装包和便携版压缩包，上传 artifact `Bettbox-windows-amd64`。
- 触发方式：`workflow_dispatch`，或推送到 `main` 时修改该 workflow 文件。

## 上游更新后应用

### 方式 A：直接 rebase 本地提交（推荐）

```bash
git fetch upstream
git rebase upstream/main
```

或运行脚本：

```bash
bash patches/apply.sh
```

### 方式 B：用补丁文件应用到最新上游

```bash
git fetch upstream
git checkout -B main upstream/main
git am --3way patches/0001-*.patch patches/0002-*.patch
```

### 冲突处理

- 源码冲突手工解决后 `git add <file>` 并继续（`git rebase --continue` 或 `git am --continue`）。
- 若生成文件（`lib/models/generated/*`、`lib/l10n/*`）冲突，可先保留上游版本，解决源码后重新生成：

```bash
flutter pub get
dart run build_runner build
dart run intl_utils:generate
```

确认无误后提交并触发 Windows 构建：

```bash
git push origin main --force-with-lease
gh workflow run build-windows.yaml --ref main
```
