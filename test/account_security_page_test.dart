// 账号安全页的注销流程回归测试。
//
// 注销是唯一能销毁云端同步空间的入口，所以两条线都要钉住：
// 密码对了就清本地登录状态并关页；密码错了只提示，本地和云端都不能动。

import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:todo/core/theme_controller.dart';
import 'package:todo/data/database.dart';
import 'package:todo/data/sync_client.dart';
import 'package:todo/features/settings/account_security_page.dart';
import 'package:todo/features/tasks/task_providers.dart';

http.Response _json(Map<String, dynamic> body, [int status = 200]) =>
    http.Response(
      jsonEncode(body),
      status,
      headers: const <String, String>{
        'content-type': 'application/json; charset=utf-8',
      },
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'sync_base_url': 'https://sync.test',
      'sync_token': 'tok-1',
      'sync_device_id': 'device-1',
      'sync_account_name': 'alice',
    });
    db = AppDatabase.forTesting(NativeDatabase.memory());
  });

  tearDown(() async {
    await db.close();
  });

  Future<void> pumpSecurityPage(
    WidgetTester tester, {
    required MockClient mock,
  }) async {
    // 页面比默认的 800x600 测试视口高，给一块竖屏再点按钮。
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          databaseProvider.overrideWithValue(db),
        ],
        child: MaterialApp(
          home: _Launcher(
            builder: (_) => AccountSecurityPage(
              clientFactory: (baseUrl, token) => SyncClient(
                baseUrl: baseUrl,
                token: token,
                client: mock,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开账号安全'));
    await tester.pumpAndSettle();
  }

  /// 打开注销对话框，填入密码并确认。
  Future<void> submitDelete(
    WidgetTester tester, {
    required String password,
  }) async {
    await tester.tap(find.text('注销账号'));
    await tester.pumpAndSettle();
    expect(find.text('永久注销'), findsOneWidget);

    final field = find.byType(TextField);
    expect(field, findsOneWidget);
    await tester.enterText(field, password);
    await tester.tap(find.text('永久注销'));
    await tester.pump();
  }

  testWidgets('密码正确：注销后清掉本地登录状态并关闭页面', (tester) async {
    var deleteCalls = 0;
    String? sentPassword;

    final mock = MockClient((request) async {
      switch (request.url.path) {
        case '/account/me':
          expect(
            request.headers.entries
                .firstWhere(
                  (e) => e.key.toLowerCase() == 'authorization',
                  orElse: () => const MapEntry('authorization', ''),
                )
                .value,
            'Bearer tok-1',
          );
          return _json(<String, dynamic>{
            'version': 1,
            'username': 'alice',
            'spaceId': 'space-1',
            'email': '',
            'emailVerified': false,
            'devices': <dynamic>[],
          });
        case '/account/delete':
          deleteCalls++;
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          sentPassword = '${body['password']}';
          return _json(<String, dynamic>{'version': 1, 'ok': true});
        default:
          return http.Response('not found', 404);
      }
    });

    await pumpSecurityPage(tester, mock: mock);
    expect(find.text('注销账号'), findsOneWidget);

    await submitDelete(tester, password: 'password123');
    // 成功后先弹 SnackBar 再 pop；SnackBar 的自动消失动画会拖住
    // pumpAndSettle，这里只推进到页面关掉为止。
    for (var i = 0; i < 40; i++) {
      await tester.pump(const Duration(milliseconds: 50));
      if (find.text('账号安全').evaluate().isEmpty) break;
    }

    expect(deleteCalls, 1);
    expect(sentPassword, 'password123');
    expect(find.text('账号安全'), findsNothing, reason: '注销完成后页面应关闭');

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('sync_base_url'), isNull);
    expect(prefs.getString('sync_token'), isNull);
    expect(prefs.getString('sync_account_name'), isNull);
    // deviceId 要留着：以后重新连接时服务端靠它认设备。
    expect(prefs.getString('sync_device_id'), 'device-1');
  });

  testWidgets('密码错了：提示服务端原话，本地登录状态不动', (tester) async {
    var deleteCalls = 0;

    final mock = MockClient((request) async {
      switch (request.url.path) {
        case '/account/me':
          return _json(<String, dynamic>{
            'version': 1,
            'username': 'alice',
            'spaceId': 'space-1',
            'devices': <dynamic>[],
          });
        case '/account/delete':
          deleteCalls++;
          return _json(
            <String, dynamic>{
              'error': 'invalid_password',
              'message': '密码不正确，账号没有被删除',
            },
            401,
          );
        default:
          return http.Response('not found', 404);
      }
    });

    await pumpSecurityPage(tester, mock: mock);
    await submitDelete(tester, password: 'wrong-password');
    await tester.pump(const Duration(milliseconds: 300));

    expect(deleteCalls, 1);
    expect(find.text('密码不正确，账号没有被删除'), findsOneWidget);
    expect(find.text('账号安全'), findsOneWidget, reason: '失败时页面不能关');

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('sync_token'), 'tok-1');
    expect(prefs.getString('sync_base_url'), 'https://sync.test');
  });

  testWidgets('没填密码：本地就拦下来，不发请求', (tester) async {
    var deleteCalls = 0;

    final mock = MockClient((request) async {
      switch (request.url.path) {
        case '/account/me':
          return _json(<String, dynamic>{
            'version': 1,
            'username': 'alice',
            'spaceId': 'space-1',
            'devices': <dynamic>[],
          });
        case '/account/delete':
          deleteCalls++;
          return _json(<String, dynamic>{'version': 1, 'ok': true});
        default:
          return http.Response('not found', 404);
      }
    });

    await pumpSecurityPage(tester, mock: mock);
    await submitDelete(tester, password: '');
    await tester.pump(const Duration(milliseconds: 300));

    expect(deleteCalls, 0);
    expect(find.text('请输入密码'), findsOneWidget);
  });

  testWidgets('没有恢复码入口；没绑邮箱时提示找不回密码', (tester) async {
    final mock = MockClient((request) async {
      switch (request.url.path) {
        case '/account/me':
          return _json(<String, dynamic>{
            'version': 1,
            'username': 'alice',
            'spaceId': 'space-1',
            'email': '',
            'emailVerified': false,
            'devices': <dynamic>[],
          });
        default:
          return http.Response('not found', 404);
      }
    });

    await pumpSecurityPage(tester, mock: mock);

    expect(find.text('重新生成恢复码'), findsNothing);
    expect(find.textContaining('没绑邮箱就找不回密码'), findsOneWidget);
  });

  testWidgets('云端已加密但本机没有密钥时，改密被拦下，避免旧数据解不开', (tester) async {
    // 云端加密（remoteE2ee=true）但本机没有 DEK —— 邮箱重置后的新设备常见。
    SharedPreferences.setMockInitialValues(<String, Object>{
      'sync_base_url': 'https://sync.test',
      'sync_token': 'tok-1',
      'sync_device_id': 'device-1',
      'sync_account_name': 'alice',
      'sync_e2ee_remote': true,
    });

    var passwordCalls = 0;
    final mock = MockClient((request) async {
      switch (request.url.path) {
        case '/account/me':
          return _json(<String, dynamic>{
            'version': 1,
            'username': 'alice',
            'spaceId': 'space-1',
            'email': 'alice@example.com',
            'emailVerified': true,
            'devices': <dynamic>[],
          });
        case '/account/password':
          passwordCalls++;
          return _json(<String, dynamic>{'version': 1, 'ok': true});
        default:
          return http.Response('not found', 404);
      }
    });

    await pumpSecurityPage(tester, mock: mock);

    await tester.tap(find.text('修改密码'));
    await tester.pump(const Duration(milliseconds: 300));

    expect(passwordCalls, 0, reason: '没有密钥时不该发出改密请求');
    expect(find.text('新密码'), findsNothing, reason: '不该弹出改密输入框');
    expect(
      find.textContaining('还没拿到加密密钥'),
      findsOneWidget,
      reason: '要明确告诉用户原因',
    );
  });

  testWidgets('数据加密不再暴露开关：默认开启，用户无从关闭', (tester) async {
    final mock = MockClient((request) async {
      switch (request.url.path) {
        case '/account/me':
          return _json(<String, dynamic>{
            'version': 1,
            'username': 'alice',
            'spaceId': 'space-1',
            'email': 'alice@example.com',
            'emailVerified': true,
            'devices': <dynamic>[],
          });
        default:
          return http.Response('not found', 404);
      }
    });

    await pumpSecurityPage(tester, mock: mock);

    expect(find.text('数据加密'), findsNothing, reason: '开关入口不能出现在设置里');
    expect(find.text('开启'), findsNothing);
    expect(find.text('解锁'), findsNothing);
    // 邮箱、改密码、退出登录、注销这些入口还在。
    expect(find.text('邮箱'), findsOneWidget);
    expect(find.text('修改密码'), findsOneWidget);
    expect(find.text('退出登录'), findsOneWidget);
    expect(find.text('注销账号'), findsOneWidget);
  });
}

/// 根路由上直接 pop 会把 Navigator 弄空，所以用一个按钮把页面 push 进去。
class _Launcher extends StatelessWidget {
  const _Launcher({required this.builder});

  final WidgetBuilder builder;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: TextButton(
          onPressed: () => Navigator.of(context).push(
            MaterialPageRoute<void>(builder: builder),
          ),
          child: const Text('打开账号安全'),
        ),
      ),
    );
  }
}
