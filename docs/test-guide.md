# 跑测试（flutter test）

## 一条命令

在 `todo/` 目录下：

```powershell
flutter test
```

当前实测：**454 个通过、1 个跳过、0 失败，13～22 秒跑完**（连跑 4 次结果一致）。
跑单个文件：`flutter test test/floating_card_test.dart`。

## 别急着说「测试跑不了」

如果输出里先出现 `Building native assets...`，那只是 Dart 在编译带 build hook 的包
（本工程是传递依赖 `cnativeapi`，把 C++ 源码编成 `cnativeapi.dll`），属于正常阶段。
判断方法只有一个：**等它跑完，看最后一行**。

- `All tests passed!` = 全过；
- `Some tests failed.` = 真失败，下面会列出文件名和用例名；
- 真卡死会是明确的报错 + 堆栈，不会只有一句「卡在 Building native assets」。

## cnativeapi 这个包不用当成障碍

- 它是**传递依赖**（不是 `pubspec.yaml` 里直接写的），hook 源码在
  `%LOCALAPPDATA%\Pub\Cache\hosted\pub.flutter-io.cn\cnativeapi-0.6.1\hook\build.dart`。
- 它用 `native_toolchain_c` 的 `CBuilder` 编译 C++，找 **MSVC** 走的是 `vswhere.exe`。
- `.dart_tool\hooks_runner\cnativeapi\` 下已有编译成功的 `cnativeapi.dll`，各目录的
  `stderr.txt` 都是空的。也就是说换一个不受执行层限制的会话，它就能编。

## `reg.exe` 与沙箱：链路是真的，但沙箱不拦它

上面「和 `reg.exe` 没关系」只对了一半：找 MSVC 确实走 `vswhere`，但**找 Windows SDK
走的是 `reg.exe`**——`vcvars64.bat` → `Common7\Tools\vsdevcmd\core\winsdk.bat` 第 251 行
的 `reg query "%1\Microsoft\Windows Kits\Installed Roots" /v "KitsRoot10"`。
这条链路是真的，怀疑「SDK 头文件没找到」时该查它。

但**在本机的 DSH 沙箱里它不会被拦**（已实测）：在 `read-only` 这一最严格的档位下跑
`reg query ... /v KitsRoot10` 返回了正确的 SDK 路径、退出码 0；`windows.h`、
`crtdbg.h` 也都读得出来。DSH 的 Windows 沙箱是「受限令牌 + Low 完整性」，
按设计只限制**写与删除**，不限制读取和启动进程。

另外，`PROGRAM BLOCKED BY SECURITY POLICY` 这句在 DSH 自己的代码里搜不到
（6077 个文件无命中），它不是 DSH 的输出。别把这句话当成沙箱拦截的证据。

| 现象 | 结论 |
| --- | --- |
| 只有 `Building native assets...`，最后 `All tests passed!` | 正常阶段，等它跑完 |
| 报 `C1083: windows.h / crtdbg.h` | 真去查 SDK：单独跑 winsdk.bat 里那条 `reg query` 看返回值，别猜 |
| 只有个别用例超时，单跑就过 | 偶发（冷缓存 + 负载），不是回归 |
| 命令直接 127 退出、stderr 有 `windows-acl-run: ...` | 沙箱自身起不来（fail-closed），这才是沙箱问题 |

### 如果报错来自别的 agent 产品（WorkBuddy / CodeBuddy / Claude Code 等）

那些产品有自己的沙箱，跟 DSH 无关，别拿 DSH 的结论套。典型症状：在它自己的
`bash` 里跑 `reg` 得到 `Permission denied` + 退出码 `126`，而同一条命令在 DSH
或普通终端里正常。

这类产品的配置在 `~/.workbuddy/settings.json` 的 `sandbox` 段：文件规则通常对工作目录
放得很宽（读写删都 allow），卡住的是**程序执行**层，而 `orderedRules.command.rules`
默认是空的。它们的 `dangerouslyDisableSandbox` 不一定真的生效。

**不要为了这个去改系统安全策略或程序黑名单。** 实际做法是分工：这类 agent 只改代码，
构建和测试交给不受沙箱限制的会话执行（本工程由 lead 代跑）。

## 偶发失败与真实失败怎么区分

`test/floating_card_test.dart` 在冷缓存、机器负载高的首次运行时，偶发过 4 条超时
（`pumpAndSettle` 没等到界面稳定）；紧接着连跑 3 次全绿。这种就是偶发，不是回归。

处理原则：

1. 先单独重跑那个文件：`flutter test test/floating_card_test.dart`；
2. 单跑通过 → 偶发，不用改代码；
3. 单跑也挂 → 真回归，按报错的 `Expected: / Actual:` 查。

## 交付前的规矩

`flutter analyze` 和 `flutter test` 都必须真跑过、贴出结果，才算验证完成。
**用文件检查（比如 aapt 看 APK 里的资源、看代码)代替跑测试不算验证**——
资源打包进去了，只能证明「文件在」，证明不了「排序逻辑对」。
