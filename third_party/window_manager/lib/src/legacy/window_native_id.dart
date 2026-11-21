// 用于规避 window_manager 0.7.0 在 Web 上的编译错误。
//
// 背景：window_manager 0.7.0 的 legacy 兼容层里写了
//   if (Platform.isWindows) return window.nativeObject.address;
// 而 nativeapi 0.6.1 的 web 实现（lib/src/web/window.dart）没有 nativeObject getter。
// dart2js 在编译 Web 时会检查所有分支（即使运行时 Platform.isWindows 为 false），
// 于是报 "The getter 'nativeObject' isn't defined for the type 'Window'"。
//
// 处理：把「取 Windows 窗口原生句柄」这一步拆到条件导入里，
// Web 版本返回 0，原生版本才真正访问 nativeObject。

export 'window_native_id_io.dart'
    if (dart.library.js_interop) 'window_native_id_web.dart';
