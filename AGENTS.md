# AGENTS.md

## 仓库背景

- `origin` 是本项目 fork（`howareyouo/Bettbox`），`upstream` 是上游（`appshubcc/Bettbox`）。
- 不使用 `.patch` 补丁文件；独有功能保存在 6 个纯源码功能提交中，机器生成文件（`lib/models/generated`、`lib/providers/generated`、`lib/l10n`）只放在末尾 1 个 `[regen]` 提交里。改动清单与维护约定见 `patches/README.md`。

## 日常提交规则（agent 自动执行）

用户让 agent 改功能、修 bug 并提交时，agent 无需用户提醒，自动按以下规则处理提交：

1. **业务源码与生成文件分开提交**：`lib/models/generated/`、`lib/providers/generated/`、`lib/l10n/` 绝不混进功能源码提交。
   - 只改普通 `.dart` 逻辑/测试：直接 `git commit` 源码与测试文件。
   - 改了 freezed/json_serializable model（`@freezed` 等）、riverpod 注解 provider，或 `arb/intl_*.arb` 文案：
     1. 先 `flutter pub get && dart run build_runner build && dart run intl_utils:generate`（Git Bash 先 `export PATH="/g/.devtools/flutter/bin:$PATH"`）。
     2. `git add` 业务源码、`arb/`、测试文件并提交（提交信息描述实际功能改动）。
     3. 单独提交生成目录：`git add lib/models/generated lib/providers/generated lib/l10n`，提交信息固定为 `chore: regenerate models and l10n [regen]`。
2. **保持 `[regen]` 集中在末尾、最多 1 个**：
   - 若提交前 `git log -1 --format=%s` 已经是 `[regen]` 尾提交，且工作区只剩新生成的产物变化：直接 `git add` 三个生成目录后 `git commit --amend --no-edit` 合并进该尾提交，不要新建第二个 `[regen]`。
   - 若功能提交在旧 `[regen]` 之上产生，或本地积累多个 `[regen]`：跑一遍 `bash patches/apply.sh`（脚本会剔除全部旧 `[regen]`、重放源码提交并在末尾重建唯一的 `[regen]`）；确认结果后再按需 `git push origin main --force-with-lease`，脚本本身不推送。
3. **`pub get` / 测试的附带改动不进提交**：本地跑完 `flutter pub get` 或 `flutter test` 后，若 `linux/`、`windows/`、`macos/` 下的插件注册生成文件出现改动（如 `generated_plugin_registrant.*`、`generated_plugins.cmake`、`GeneratedPluginRegistrant.swift`），提交前执行 `git checkout --` 还原这些文件。
4. **小提交堆积时主动收敛**：同一功能的小提交变多（如同一文件被 3 个以上零散提交反复修改）时，优先用 `git commit --fixup=<对应功能提交>` + `GIT_SEQUENCE_EDITOR=: git rebase -i --autosquash upstream/main` squash 回对应功能提交（重写历史后推送用 `--force-with-lease`）。6 个功能提交的归属见 `patches/README.md`。
5. 本机同步上游、改完功能后若需要本机生效，推送与 CI 覆盖安装流程严格按下一节执行。

## 同步上游并应用本地 patch

**触发条件**：用户要求同步上游、更新到最新 upstream，或应用本项目 patch 时。

1. 运行 `bash patches/apply.sh`（自动 fetch、建 `backup/pre-sync-*` 备份分支、跳过 `[regen]` 提交做 rebase、结束后重跑 `build_runner` 和 `intl_utils` 并生成新 `[regen]` 提交；已开启 `rerere`）。
2. 若停在源码冲突：手工解决后 `git add <file>`（不要 commit），再次运行 `bash patches/apply.sh` 继续。放弃：`git rebase --abort` 后 `git reset --hard` 到脚本打印的备份分支。
3. 新增功能/修 bug 的小提交在同步前尽量 squash 回对应功能提交；不要把生成文件混进功能提交。

**完成标准**：`git log --oneline upstream/main..main` 为 6 个功能提交 + 至多 1 个 `[regen]` 尾提交，`git status` 干净。

## 构建与发布（Windows）

本机无构建环境，一律走 GitHub Actions CI；产物覆盖到 `F:\Program Files\Bettbox`。

- `portable` 是指向用户数据目录的符号链接（如 `F:\OneDrive\software\AppConfig\Bettbox`），**绝不删除、替换或写入**；zip 内只有 `portable/.keep` 占位文件，必须跳过。
- Bettbox 提供本机网络，停掉会断会话；「停 → 覆盖 → 启动」做成**本机独立后台脚本**一次完成，启动用 `powershell Start-Process`（本会话 `cmd start` 被拒 `Access is denied`）。

1. 推送：`git push origin main`（重写历史后加 `--force-with-lease`）。
2. 触发并后台等待（约 10 分钟）：

   ```bash
   gh workflow run build-windows.yaml --ref main
   gh run watch <run-id> --exit-status
   ```

3. 趁 Bettbox 运行下载并解压到暂存区（zip 顶层为 `Bettbox/`）：

   ```bash
   gh run download <run-id> -n Bettbox-windows-amd64 -D /tmp/_bettbox_artifacts
   rm -rf /tmp/_bettbox_staging
   unzip -oqq /tmp/_bettbox_artifacts/Bettbox-*-windows-amd64-portable.zip -d /tmp/_bettbox_staging
   ```

4. 写切换脚本 `/tmp/_bettbox_artifacts/upgrade.sh`，**后台延迟数秒**执行（等当轮回复收尾后再断网，通常 5 秒足够；断网约 10 秒）：

   ```bash
   #!/usr/bin/bash
   LNG=/tmp/_bettbox_artifacts/upgrade.log
   {
     echo "=== switch start: $(date)"
     for p in Bettbox.exe BettboxCore.exe BettboxHelperService.exe WindowsLoopbackManager.exe; do
       taskkill //F //T //IM $p
     done
     sleep 2
     for f in /tmp/_bettbox_staging/Bettbox/*; do
       b="${f##*/}"
       if [ "$b" = "portable" ]; then continue; fi
       cp -rf "$f" "F:/Program Files/Bettbox/" || echo "FAILED copy $b"
     done
     powershell -NoProfile -Command "Start-Process 'F:\Program Files\Bettbox\Bettbox.exe'"
     sleep 6
     tasklist //FI "IMAGENAME eq Bettbox.exe"
     echo "=== switch done: $(date)"
   } > "$LNG" 2>&1
   ```

   执行：`sleep 5 && bash /tmp/_bettbox_artifacts/upgrade.sh`（`run_in_background: true`）。

5. 核验：读 `upgrade.log`；`tasklist` 有 `Bettbox.exe` / `BettboxCore.exe`；安装文件与暂存区 MD5 一致；`ls -la "F:/Program Files/Bettbox/portable"` 链接完好；`git ls-remote origin` 通。

**完成标准**：workflow `success`，产物已覆盖，`portable` 及用户数据完好，新版可正常启动且网络恢复。

## 参考

- 本项目独有修改、补丁说明与冲突处理：`patches/README.md`
- 仅 Windows 构建 workflow：`.github/workflows/build-windows.yaml`
