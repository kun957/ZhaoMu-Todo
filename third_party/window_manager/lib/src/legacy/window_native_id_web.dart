// Web：nativeapi 的 web 实现没有 nativeObject，这里永远返回 0。
//
// window_manager 的桌面窗口能力在 Web 上本来就不生效（项目里也用 kIsWeb 跳过），
// 所以这个返回值不会被真正使用，只是为了能通过 dart2js 编译。

import 'package:nativeapi/nativeapi.dart' as nativeapi;

int windowNativeObjectAddress(nativeapi.Window window) => 0;
