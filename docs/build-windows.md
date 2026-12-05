# Windows 版构建（安装包）

## 一条命令

在 `todo/` 目录下执行：

```powershell
powershell -ExecutionPolicy Bypass -File tool/build_windows_installer.ps1
```

产物：`dist/zhaomu-todo-<版本>-windows-setup.exe`。

## 唯一的常见坑：先关掉正在运行的朝暮Todo

`flutter build windows` 的最后一步是链接（覆盖写出）
`build/windows/x64/runner/Release/todo.exe`。只要桌面上那个朝暮Todo还开着，
Windows 就锁着这个文件，链接会失败，报：

```
LINK : fatal error LNK1104: 无法打开文件"...\runner\Release\todo.exe"
```

**这不是环境问题，也不是 SDK 问题**，就是目标文件被自己占着。
能走到 LINK 这一步，就说明头文件、编译器、Windows SDK 全都已经找到了。

处理（任选其一）：

- 手动关掉朝暮Todo窗口；
- 或者：

```powershell
Get-Process todo -ErrorAction SilentlyContinue | Stop-Process -Force
```

关掉后重跑脚本即可，增量构建通常 10 秒内完成。

## 不要做的事

- **不要去改系统安全策略或程序黑名单**。`reg.exe`、Windows SDK 在这台机器上都是好的，
  给 `reg.exe` 加白名单解决不了 `LNK1104`，只会白改系统设置。
- 不要把 `Release\data\app.so` 手动拷到 `build\windows\` 根目录。那个位置没有任何意义，
  正常产物在 `build\windows\x64\runner\Release\data\app.so`，Inno Setup 直接从那里取。

## 怎么读报错

flutter 输出很长，判断成败只看最后几行：

- `√ Built build\windows\x64\runner\Release\todo.exe` = 成功；
- `Build process failed.` 加上面一条 `fatal error` = 失败，按错误码查：

| 错误码 | 含义 | 处理 |
| --- | --- | --- |
| `LNK1104` | 目标文件被占用，写不进去 | 关掉正在运行的朝暮Todo，重跑 |
| `C1083` | 真找不到头文件 | 这时才需要查 VS / Windows SDK 是否安装 |
| `LNK1181` | 找不到某个 .lib | 检查 `windows/` 里插件依赖是否完整 |

环境自检（真怀疑环境时再跑）：

```powershell
& reg.exe query "HKLM\SOFTWARE\Microsoft\Windows Kits\Installed Roots" /v KitsRoot10
& "C:\Program Files (x86)\Microsoft Visual Studio\Installer\vswhere.exe" -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
```

两条都有正常输出，就说明 Windows SDK 和 Visual Studio 都装好了，不用再折腾环境。
