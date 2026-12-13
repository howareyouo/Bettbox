# android_stubs — Android 实现占位包

本 fork 只发布 Windows 产物（见 `AGENTS.md`）。Android 平台实现包在 Windows 构建里
不被注册、也不参与编译，却会把整条 Android 侧依赖悬在依赖图里（`*_android` →
`flutter_plugin_android_lifecycle`，`path_provider_android` /
`shared_preferences_android` → `jni`/`jni_flutter`）。

pub 的 `dependency_overrides` 只接受版本约束，不能把包指向“另一个包”，所以这里放一组
`0.0.1` 的本地占位包（`publish_to: none`），由
`build_windows_only.sh` 步骤 3.55 覆盖到对应实现包上：

| 占位包 | 顶替 | 说明 |
|---|---|---|
| `path_provider_android` | 同上 | 依赖 `path_provider_platform_interface` |
| `shared_preferences_android` | 同上 | 依赖 `shared_preferences_platform_interface` |
| `image_picker_android` | 同上 | 依赖 `image_picker_platform_interface` |
| `url_launcher_android` | 同上 | 依赖 `url_launcher_platform_interface` |
| `android_file_picker` | 同上 | 依赖 `file_picker_platform_interface` |
| `flutter_plugin_android_lifecycle` | 同上 | 仅 image_picker_android 使用，空包 |

效果：解析出来的包集合不变（父包仍带这些依赖名），但这些条目指向本地空包，
`pubspec.lock` 里没有 jni，也不再有 Android 实现代码。

**jni / jni_flutter / jni_util 没有占位包**：`path_provider_android` 与
`shared_preferences_android` 换成上面的占位包后，依赖图里再没有任何包按名字依赖它们，
直接的空壳也一并删除。若以后某个新插件又拉进 jni，`build_windows_only.sh` 的 3.8
断言会让 sync 失败——此时再把它登记进 `ANDROID_ONLY_STUBS` 并建空壳，或优先评估能否
把来源包也换成占位包。

**新增/升级联邦插件时**：

- 某插件的 Android 实现自己拉进了新的 Android 专属依赖（AppCompat、jni、生命周期等）
  → 在 `windows_only/android_stubs/<包名>/` 建一个同样的占位包，并在脚本顶部
  `ANDROID_IMPL_STUBS` / `ANDROID_ONLY_STUBS` 里加一行；
- 占位包 `implements:` 声明要跟着上级插件名改——它让 pub 仍把该插件视为有实现方的
  联邦插件（否则部分插件在 `flutter pub get` 时报 `does not have a concrete
  implementation for any platform`）。
- 本目录不进 main 的依赖图（main 的 pubspec 不引用它），只有 windows-only 分支
  的 override 指向它。
