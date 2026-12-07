// 账号页的回归测试。
//
// 注册流程约定：点「发送验证码」只往邮箱发码，不创建账号、不碰同步空间；
// 真正的建号在点「注册」时一次完成，服务端核过验证码才建号，并把邮箱
// 一起绑上。注册不需要邀请码，也不送任何云同步时长。这里用一个假服务端
// 钉住这个顺序。
//
// 恢复码已经下架：忘记密码只有「邮箱验证码」这一条路，绑定账号也必须
// 留一个能收信的邮箱。

import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:todo/core/official_server.dart';
import 'package:todo/core/theme_controller.dart';
import 'package:todo/data/database.dart';
import 'package:todo/data/sync_client.dart';
import 'package:todo/features/settings/account_page.dart';
import 'package:todo/features/tasks/task_providers.dart';

http.Response _json(Map<String, dynamic> body, [int status = 200]) =>
    http.Response(
      jsonEncode(body),
      status,
      headers: const <String, String>{
        'content-type': 'application/json; charset=utf-8',
      },
    );

Map<String, dynamic> _body(http.Request request) =>
    jsonDecode(utf8.decode(request.bodyBytes)) as Map<String, dynamic>;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'sync_base_url': 'https://sync.test',
      'sync_token': '',
      'sync_device_id': 'device-1234',
    });
    db = AppDatabase.forTesting(NativeDatabase.memory());
  });

  tearDown(() async {
    await db.close();
  });

  Future<void> pumpAccountPage(
    WidgetTester tester, {
    required MockClient mock,
    AccountMode mode = AccountMode.register,
    String baseUrl = 'https://sync.test',
  }) async {
    // 账号页表单比默认的 800x600 测试视口高，给一块竖屏尺寸再点按钮。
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
            builder: (_) => AccountPage(
              mode: mode,
              baseUrl: baseUrl,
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
    await tester.tap(find.text('打开账号页'));
    await tester.pumpAndSettle();
  }

  testWidgets('发送验证码不建号，注册时才带上邮箱和验证码', (tester) async {
    final paths = <String>[];
    final mock = MockClient((request) async {
      final path = request.url.path;
      paths.add(path);

      switch (path) {
        case '/account/signup/code':
          expect(_body(request)['email'], 'alice@example.com');
          return _json(<String, dynamic>{'version': 1, 'ok': true});
        case '/account/register':
          final body = _body(request);
          expect(body['email'], 'alice@example.com');
          expect(body['emailCode'], '123456');
          expect(body['username'], 'alice');
          return _json(<String, dynamic>{
            'version': 1,
            'username': 'alice',
            'spaceId': 'space-1',
            'token': 'tok-new',
          });
        default:
          return http.Response('not found', 404);
      }
    });

    await pumpAccountPage(tester, mock: mock);

    final fields = find.byType(TextField);
    await tester.enterText(fields.at(0), 'alice');
    await tester.enterText(fields.at(1), 'password123');
    await tester.enterText(fields.at(2), 'password123');
    await tester.enterText(fields.at(3), 'alice@example.com');

    await tester.ensureVisible(find.text('发送验证码'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('发送验证码'));
    await _pumpUntil(tester, find.textContaining('验证码已发到'));

    // 关键：发码阶段不能建账号。
    expect(paths, equals(<String>['/account/signup/code']));

    final codeField = find.byWidgetPredicate(
      (widget) =>
          widget is TextField && widget.decoration?.hintText == '6 位验证码',
    );
    await tester.enterText(codeField, '123456');

    await tester.ensureVisible(find.text('注册'));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.text('注册'));
    for (var i = 0; i < 40; i++) {
      await tester.pump(const Duration(milliseconds: 50));
      if (find.text('注册账号').evaluate().isEmpty) break;
    }

    expect(paths, contains('/account/register'));
    expect(find.text('注册账号'), findsNothing, reason: '注册成功后页面应关闭');
  });

  testWidgets('注册不填邮箱会被拦下来', (tester) async {
    final mock = MockClient((request) async {
      return http.Response('should not be called', 500);
    });

    await pumpAccountPage(tester, mock: mock);

    final fields = find.byType(TextField);
    await tester.enterText(fields.at(0), 'bob');
    await tester.enterText(fields.at(1), 'password123');
    await tester.enterText(fields.at(2), 'password123');

    await tester.ensureVisible(find.text('发送验证码'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('发送验证码'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.text('先填邮箱'), findsOneWidget);
  });

  testWidgets('没发验证码就点注册会被拦下来', (tester) async {
    final mock = MockClient((request) async {
      return http.Response('should not be called', 500);
    });

    await pumpAccountPage(tester, mock: mock);

    final fields = find.byType(TextField);
    await tester.enterText(fields.at(0), 'carol');
    await tester.enterText(fields.at(1), 'password123');
    await tester.enterText(fields.at(2), 'password123');
    await tester.enterText(fields.at(3), 'carol@example.com');

    await tester.ensureVisible(find.text('注册'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('注册'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.text('先点「发送验证码」'), findsOneWidget);
  });

  testWidgets('忘记密码直接进邮箱找回，不再有恢复码入口', (tester) async {
    final mock = MockClient((request) async {
      return http.Response('should not be called', 500);
    });

    await pumpAccountPage(tester, mock: mock, mode: AccountMode.login);
    expect(find.text('恢复码'), findsNothing, reason: '恢复码机制已经下架');

    await tester.ensureVisible(find.text('忘记密码'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('忘记密码'));
    await tester.pumpAndSettle();

    expect(find.text('用邮箱找回'), findsOneWidget);
  });

  testWidgets('可以用注册邮箱登录：请求带 identifier，并保留 username 兜底', (tester) async {
    Map<String, String>? kdfQuery;
    Map<String, dynamic>? loginBody;

    final mock = MockClient((request) async {
      switch (request.url.path) {
        case '/account/kdf':
          // 登录迁移时还会用 token 再查一次 kdf（无 identifier），别覆盖掉
          // 这里要断言的「登录前按账号查 salt」那一次。
          if (request.url.queryParameters['identifier']?.isNotEmpty == true) {
            kdfQuery = request.url.queryParameters;
          }
          return _json(<String, dynamic>{
            'version': 1,
            'salt': 'c2FsdA==',
            'iterations': 1,
            'e2ee': false,
          });
        case '/account/login':
          loginBody = _body(request);
          return _json(<String, dynamic>{
            'version': 1,
            'username': 'alice',
            'spaceId': 'space-1',
            'token': 'tok-email-login',
          });
        case '/account/e2ee/enable':
          // 存量明文账号登录时会自动开加密；让迁移走完，别用 404 打断。
          return _json(<String, dynamic>{'version': 1, 'e2ee': true});
        default:
          return http.Response('not found', 404);
      }
    });

    await pumpAccountPage(tester, mock: mock, mode: AccountMode.login);

    final fields = find.byType(TextField);
    // 登录模式只有一个标识框，这里故意填邮箱而不是用户名。
    await tester.enterText(fields.at(0), 'alice@example.com');
    await tester.enterText(fields.at(1), 'password123');

    await tester.ensureVisible(find.text('登录'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('登录'));
    // 存量账号登录后会跑一次自动加密迁移，比原来多几个异步步骤，多泵几帧。
    for (var i = 0; i < 120; i++) {
      await tester.pump(const Duration(milliseconds: 50));
      if (find.text('登录账号').evaluate().isEmpty) break;
    }

    expect(kdfQuery?['identifier'], 'alice@example.com');
    expect(
      kdfQuery?['username'],
      'alice@example.com',
      reason: '老服务端只认 username，同值再带一份兜底',
    );
    expect(loginBody?['identifier'], 'alice@example.com');
    expect(
      loginBody?['username'],
      'alice@example.com',
      reason: '登录请求也要保留 username，兼容旧 worker',
    );
    expect(find.text('登录账号'), findsNothing, reason: '登录成功后页面应关闭');
  });

  testWidgets('存量明文账号登录时自动开加密，用户不用做任何设置', (tester) async {
    var enableCalls = 0;
    Map<String, dynamic>? enableBody;

    final mock = MockClient((request) async {
      switch (request.url.path) {
        case '/account/kdf':
          return _json(<String, dynamic>{
            'version': 1,
            'salt': 'c2FsdA==',
            'iterations': 1,
            'e2ee': false,
          });
        case '/account/login':
          // 存量账号：服务端说没加密，login 也不带 DEK。
          return _json(<String, dynamic>{
            'version': 1,
            'username': 'alice',
            'spaceId': 'space-1',
            'token': 'tok-legacy',
          });
        case '/account/e2ee/enable':
          enableCalls++;
          enableBody = _body(request);
          return _json(<String, dynamic>{'version': 1, 'e2ee': true});
        default:
          return http.Response('not found', 404);
      }
    });

    await pumpAccountPage(tester, mock: mock, mode: AccountMode.login);
    final fields = find.byType(TextField);
    await tester.enterText(fields.at(0), 'alice');
    await tester.enterText(fields.at(1), 'password123');
    await tester.ensureVisible(find.text('登录'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('登录'));
    for (var i = 0; i < 120; i++) {
      await tester.pump(const Duration(milliseconds: 50));
      if (find.text('登录账号').evaluate().isEmpty) break;
    }

    expect(enableCalls, 1, reason: '存量明文账号登录应无感开启加密');
    expect(enableBody?['verifier'], isNotEmpty, reason: '用登录密码算 verifier 让服务端核对');
    expect(enableBody?['dekWrapped'], isNotEmpty, reason: '用登录密码包一份 DEK 上行');
    expect(find.text('登录账号'), findsNothing, reason: '迁移不能阻断登录');
  });

  testWidgets('服务端不支持加密时保持明文，不阻断登录', (tester) async {
    final mock = MockClient((request) async {
      switch (request.url.path) {
        case '/account/kdf':
          // 老部署没有 /account/kdf：返回 404。
          return http.Response('not found', 404);
        case '/account/login':
          return _json(<String, dynamic>{
            'version': 1,
            'username': 'alice',
            'spaceId': 'space-1',
            'token': 'tok-legacy',
          });
        default:
          return http.Response('not found', 404);
      }
    });

    await pumpAccountPage(tester, mock: mock, mode: AccountMode.login);
    final fields = find.byType(TextField);
    await tester.enterText(fields.at(0), 'alice');
    await tester.enterText(fields.at(1), 'password123');
    await tester.ensureVisible(find.text('登录'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('登录'));
    for (var i = 0; i < 120; i++) {
      await tester.pump(const Duration(milliseconds: 50));
      if (find.text('登录账号').evaluate().isEmpty) break;
    }

    expect(find.text('登录账号'), findsNothing, reason: '服务端不支持加密也要能登录');
  });

  testWidgets('注册时用户名带 @ 会被拦下，并指向邮箱那一栏', (tester) async {
    final mock = MockClient((request) async {
      return http.Response('should not be called', 500);
    });

    await pumpAccountPage(tester, mock: mock);

    final fields = find.byType(TextField);
    // 用户很容易把邮箱填进「用户名」这一栏。
    await tester.enterText(fields.at(0), 'alice@example.com');
    await tester.enterText(fields.at(1), 'password123');
    await tester.enterText(fields.at(2), 'password123');

    await tester.ensureVisible(find.text('注册'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('注册'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.text('用户名不能带 @；邮箱请填到下面的「邮箱」一栏'), findsOneWidget);
  });

  testWidgets('绑定账号必须填邮箱', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'sync_base_url': 'https://sync.test',
      'sync_token': 'tok-old',
      'sync_device_id': 'device-1234',
    });

    final mock = MockClient((request) async {
      return http.Response('should not be called', 500);
    });

    await pumpAccountPage(tester, mock: mock, mode: AccountMode.bind);

    final fields = find.byType(TextField);
    await tester.enterText(fields.at(0), 'dave');
    await tester.enterText(fields.at(1), 'password123');
    await tester.enterText(fields.at(2), 'password123');

    await tester.ensureVisible(find.text('绑定到账号'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('绑定到账号'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.text('绑定账号也要填邮箱：以后忘记密码靠它找回'), findsOneWidget);
  });

  testWidgets('没连过服务器时注册默认打官方地址', (tester) async {
    // 全新设备：本地既没有地址也没有 token。
    SharedPreferences.setMockInitialValues(<String, Object>{
      'sync_device_id': 'device-1234',
    });

    Uri? called;
    final mock = MockClient((request) async {
      called = request.url;
      return _json(<String, dynamic>{'version': 1, 'ok': true});
    });

    await pumpAccountPage(tester, mock: mock, baseUrl: '');

    // 服务地址不用填，「发送验证码」直接可用。
    final fields = find.byType(TextField);
    await tester.enterText(fields.at(0), 'erin');
    await tester.enterText(fields.at(1), 'password123');
    await tester.enterText(fields.at(2), 'password123');
    await tester.enterText(fields.at(3), 'erin@example.com');

    await tester.ensureVisible(find.text('发送验证码'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('发送验证码'));
    await _pumpUntil(tester, find.textContaining('验证码已发到'));

    expect(called, isNotNull);
    expect(
      called!.origin,
      Uri.parse(kOfficialServerUrl).origin,
      reason: '没填地址就该落到官方服务器，而不是报「请先填写服务地址」',
    );
  });

  testWidgets('官方地址不摆在界面上', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'sync_device_id': 'device-1234',
    });
    final mock = MockClient((request) async => http.Response('x', 500));

    await pumpAccountPage(tester, mock: mock, baseUrl: '');

    // 收起状态：只写「官方服务器」，没有 URL。
    expect(find.text('官方服务器 · 不用改'), findsOneWidget);
    expect(find.textContaining('sync.ykp957.xyz'), findsNothing);

    // 展开也一样：输入框留空，URL 不出现在任何地方。
    await tester.tap(find.text('服务器'));
    await tester.pumpAndSettle();
    expect(find.textContaining('sync.ykp957.xyz'), findsNothing);
  });
}

/// 一直 pump 到 [finder] 命中，最多 [tries] 帧。用于等待无限动画
/// （按钮里的转圈）期间的界面变化。
Future<void> _pumpUntil(
  WidgetTester tester,
  Finder finder, {
  int tries = 40,
}) async {
  for (var i = 0; i < tries; i++) {
    await tester.pump(const Duration(milliseconds: 50));
    if (finder.evaluate().isNotEmpty) return;
  }
}

/// 根路由上直接 pop 会把 Navigator 弄空，所以用一个按钮把账号页 push 进去。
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
          child: const Text('打开账号页'),
        ),
      ),
    );
  }
}
