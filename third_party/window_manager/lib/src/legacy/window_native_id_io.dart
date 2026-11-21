// 原生平台（Windows / macOS / Linux）：真实读取窗口对象。
//
// 这里是 dart:io 平台，nativeapi 的实现里 Window 有 nativeObject，
// 可以直接访问，与 window_manager 0.7.0 原实现一致。

import 'package:nativeapi/nativeapi.dart' as nativeapi;

/// 返回 Windows 上的 HWND（int 形式）。其他平台调用方不会用到这个分支。
int windowNativeObjectAddress(nativeapi.Window window) {
  return window.nativeObject.address;
}
