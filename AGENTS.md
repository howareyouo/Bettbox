# AGENTS.md

## 仓库背景

- `origin` 是本项目 fork（`howareyouo/Bettbox`），`upstream` 是上游（`appshubcc/Bettbox`）。
- 本项目独有改动保存在 `patches/` 下的补丁文件与本地提交中；改动清单与应用细节以 `patches/README.md` 为准。

## 同步上游并应用本地 patch

**触发条件**：用户要求同步上游、更新到最新 upstream，或应用本项目 patch 时。

1. 获取上游并重放本地提交：`bash patches/apply.sh`（等价 `git fetch upstream && git rebase upstream/main`）。
2. 冲突按 `patches/README.md`「冲突处理」：
   - 源码冲突：手工解决后 `git add <file> && git rebase --continue`。
   - 生成文件（`lib/models/generated/*`、`lib/l10n/*`）冲突：保留上游版本，解决源码后重新生成：`flutter pub get` / `dart run build_runner build` / `dart run intl_utils:generate`，再 `git add` 并 `--continue`。
   - 放弃：`git rebase --abort`。
3. 无法 rebase 时改用补丁：`git fetch upstream && git checkout -B main upstream/main && git am --3way patches/0001-*.patch patches/0002-*.patch`。

**完成标准**：`git log --oneline upstream/main..main` 只含本项目专有提交，`git status` 干净。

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
   gh run download <run-id> -n Bettbox-windows-amd64 -D /f/_bettbox_artifacts
   rm -rf /f/_bettbox_staging
   unzip -oqq /f/_bettbox_artifacts/Bettbox-*-windows-amd64-portable.zip -d /f/_bettbox_staging
   ```

4. 写切换脚本 `F:/_bettbox_artifacts/upgrade.sh`，**后台延迟数秒**执行（等当轮回复收尾后再断网，通常 5 秒足够；断网约 10 秒）：

   ```bash
   #!/usr/bin/bash
   LNG=/f/_bettbox_artifacts/upgrade.log
   {
     echo "=== switch start: $(date)"
     for p in Bettbox.exe BettboxCore.exe BettboxHelperService.exe WindowsLoopbackManager.exe; do
       taskkill //F //T //IM $p
     done
     sleep 2
     for f in /f/_bettbox_staging/Bettbox/*; do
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

   执行：`sleep 5 && bash /f/_bettbox_artifacts/upgrade.sh`（`run_in_background: true`）。

5. 核验：读 `upgrade.log`；`tasklist` 有 `Bettbox.exe` / `BettboxCore.exe`；安装文件与暂存区 MD5 一致；`ls -la "F:/Program Files/Bettbox/portable"` 链接完好；`git ls-remote origin` 通。

**完成标准**：workflow `success`，产物已覆盖，`portable` 及用户数据完好，新版可正常启动且网络恢复。

## 参考

- 本项目独有修改、补丁说明与冲突处理：`patches/README.md`
- 仅 Windows 构建 workflow：`.github/workflows/build-windows.yaml`
