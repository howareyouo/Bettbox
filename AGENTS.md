# AGENTS.md

## 仓库背景

- `origin` 是本项目 fork（`howareyouo/Bettbox`），`upstream` 是上游（`appshubcc/Bettbox`）。
- 本项目独有改动保存在 `patches/` 下的补丁文件与本地提交中；改动清单和应用细节以 `patches/README.md` 为准。

## 同步上游并应用本地 patch

**触发条件**：用户要求同步上游、更新到最新 upstream，或应用本项目 patch 时。

1. 获取上游并重放本地提交：

   ```bash
   bash patches/apply.sh
   ```

   脚本等价于 `git fetch upstream && git rebase upstream/main`，会把本地专有提交变基到最新 `upstream/main`。

   **完成标准**：命令成功结束，`git log --oneline upstream/main..main` 只包含本项目专有提交。

2. 如发生冲突，按 `patches/README.md` 的「冲突处理」执行：

   - 源码冲突：手工解决后 `git add <file>`，执行 `git rebase --continue`。
   - 生成文件（`lib/models/generated/*`、`lib/l10n/*`）冲突：先保留上游版本，解决源码后重新生成：

     ```bash
     flutter pub get
     dart run build_runner build
     dart run intl_utils:generate
     ```

     再 `git add <file>` 并 `git rebase --continue`。
   - 需要放弃时执行 `git rebase --abort`。

   **完成标准**：rebase 完成且 `git status` 显示工作区干净。

3. 无法用 rebase（例如分支已分叉或只需重放补丁）时，改用补丁文件：

   ```bash
   git fetch upstream
   git checkout -B main upstream/main
   git am --3way patches/0001-*.patch patches/0002-*.patch
   ```

   **完成标准**：`git log --oneline upstream/main..main` 显示两个本地提交且无冲突。

## 构建与发布（Windows）

本机没有构建环境，一律通过 GitHub Actions CI 构建；构建完成后下载产物，覆盖到本机安装目录 `F:\Program Files\Bettbox`（覆盖时保留 `portable/` 数据目录，即应用配置/订阅等用户数据所在处，切勿删除或整体替换它）：

1. 将同步后的 `main` 推送到 `origin`：`git push origin main`（重写历史后使用 `git push origin main --force-with-lease`）。
2. 触发 workflow：`gh workflow run build-windows.yaml --ref main`。
3. 等待：`gh run watch <run-id> --exit-status`。
4. 停掉运行中的 Bettbox/HelperService 释放文件占用；停掉后立即重启旧版 `Bettbox.exe` 恢复网络（下载期间网络不断线）：

   ```bash
   gh run download <run-id> -n Bettbox-windows-amd64 -D /f/_bettbox_artifacts
   ```

5. 再停一次应用，解压覆盖（`tar -xf` 只覆盖包内文件，`portable/` 及其中数据目录自动保留）：

   ```bash
   tar -xf /f/_bettbox_artifacts/Bettbox-*-windows-amd64-portable.zip -C "F:/Program Files/Bettbox"
   ```

6. 启动新版：`'/f/Program Files/Bettbox/Bettbox.exe'`。

**完成标准**：workflow 结论为 `success`，产物已覆盖到 `F:\Program Files\Bettbox`，`portable/` 完好，新版可正常启动。

## 参考

- 本项目独有修改、补丁说明与冲突处理：`patches/README.md`
- 仅 Windows 构建 workflow：`.github/workflows/build-windows.yaml`
