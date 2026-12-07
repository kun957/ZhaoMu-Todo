import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/official_server.dart';
import '../../core/theme_controller.dart';
import '../../data/attachment_sync.dart';
import '../../data/database.dart';
import '../../data/space.dart';
import '../../data/space_store.dart';
import '../../data/space_transfer.dart';
import '../../data/sync_client.dart';
import '../../data/sync_controller.dart';
import '../../data/sync_service.dart';
import '../../data/sync_store.dart';
import '../tasks/task_providers.dart';
import 'email_recover_page.dart';
import 'space_transfer_dialog.dart';

/// 账号页要干的事。
enum AccountMode {
  /// 已有账号，登录。
  login,

  /// 新用户：注册 = 开通一份同步空间。
  register,

  /// 老用户：把已经用同步码连上的空间绑定到账号。
  bind,
}

/// 登录 / 注册 / 绑定。
///
/// 对外只暴露账号密码，同步码退回幕后：登录成功后服务端签发一枚
/// **本设备专属**的 token，App 把它当成同步码存起来，同步引擎照旧跑。
///
/// 忘记密码不在这里：没有恢复码了，统一走 [EmailRecoverPage]（邮箱验证码）。
/// 这个页面只写 SharedPreferences 里的连接配置，**不碰本地数据库** ——
/// 登录失败、网络失败都不会影响已经记下的任务。
class AccountPage extends ConsumerStatefulWidget {
  const AccountPage({
    super.key,
    this.mode = AccountMode.login,
    this.baseUrl = '',
    this.clientFactory,
  });

  final AccountMode mode;

  /// 进来时预填的服务地址；空串则读本地已保存的地址。
  final String baseUrl;

  /// 测试钩子：创建 [SyncClient] 的方式。生产环境留空。
  final SyncClientFactory? clientFactory;

  @override
  ConsumerState<AccountPage> createState() => _AccountPageState();
}

class _AccountPageState extends ConsumerState<AccountPage> {
  late AccountMode _mode = widget.mode;

  final TextEditingController _username = TextEditingController();
  final TextEditingController _password = TextEditingController();
  final TextEditingController _confirm = TextEditingController();
  final TextEditingController _email = TextEditingController();
  final TextEditingController _code = TextEditingController();
  final TextEditingController _baseUrl = TextEditingController();

  bool _busy = false;
  String? _error;

  /// 最近一次验证码发到了哪个邮箱。注册时服务端只认这个邮箱的码。
  String _codeSentEmail = '';

  int _countdown = 0;
  Timer? _codeTimer;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _codeTimer?.cancel();
    _username.dispose();
    _password.dispose();
    _confirm.dispose();
    _email.dispose();
    _code.dispose();
    _baseUrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final config = await ref.read(syncStoreProvider).load();
    if (!mounted) return;
    // 官方地址不在界面上露出来：留空就代表「用官方」，只有自建才把内容填进去。
    // 之前登录过官方的人 prefs 里存着地址，这里也把它折成空，别让 URL 出现在输入框。
    final saved = widget.baseUrl.trim().isNotEmpty
        ? widget.baseUrl.trim()
        : config.baseUrl.trim();
    _baseUrl.text = isOfficialServer(saved) ? '' : saved;
    setState(() {});
  }

  SyncClient _newClient(String baseUrl, String token) =>
      widget.clientFactory?.call(baseUrl, token) ??
      SyncClient(baseUrl: baseUrl, token: token);

  String get _title => switch (_mode) {
        AccountMode.login => '登录账号',
        AccountMode.register => '注册账号',
        AccountMode.bind => '绑定账号',
      };

  String get _subtitle => switch (_mode) {
        AccountMode.login => '手机和电脑登录同一个账号，就自动共用一份待办。',
        // 注册只是建账号，不送任何时长：云同步要等兑换码或付费开通。
        // 这句话必须写在注册前，免得用户以为「注册完就能同步」。
        AccountMode.register =>
          '填好邮箱点「发送验证码」，把收到的 6 位码填进下面的框。'
              '注册后云同步需要开通（兑换码或扫码付费）。',
        AccountMode.bind =>
          '把当前这份同步空间绑定到账号。以后换设备只要登录，不用再填同步码。',
      };

  String get _submitLabel => switch (_mode) {
        AccountMode.login => '登录',
        // 注册只是建账号（不送时长），所以按钮不写「开通」。
        AccountMode.register => '注册',
        AccountMode.bind => '绑定到账号',
      };

  /// 验证码旁边那个按钮的字。
  String get _sendCodeLabel {
    if (_countdown > 0) return '${_countdown}s 后重发';
    return _codeSentEmail.isEmpty ? '发送验证码' : '重新发送';
  }

  String get _codeHint {
    if (_codeSentEmail.isEmpty) return '';
    return '验证码已发到 $_codeSentEmail，10 分钟内有效';
  }

  Future<void> _submit() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });

    final store = ref.read(syncStoreProvider);
    SyncClient? client;
    try {
      final config = await store.load();
      final baseUrl = _requireBaseUrl();

      // 登录时这一栏是「账号或邮箱」，注册/绑定时是用户名 —— 同一个输入框。
      final identifier = _username.text.trim();
      final password = _password.text;
      final email = _email.text.trim();
      final deviceId = config.deviceId;
      final deviceName = config.deviceName.trim().isEmpty
          ? defaultDeviceName()
          : config.deviceName.trim();

      if (_mode == AccountMode.bind) {
        if (password != _confirm.text) {
          throw const SyncApiException('两次输入的密码不一样');
        }
      }

      final AccountSession session;
      switch (_mode) {
        case AccountMode.login:
          if (identifier.isEmpty) {
            throw const SyncApiException('先填账号或邮箱');
          }
          client = _newClient(baseUrl, '');
          session = await client.login(
            identifier: identifier,
            password: password,
            deviceId: deviceId,
            deviceName: deviceName,
          );
        case AccountMode.register:
          _validateRegisterForm();
          client = _newClient(baseUrl, '');
          session = await client.register(
            username: identifier,
            password: password,
            deviceId: deviceId,
            deviceName: deviceName,
            email: email,
            emailCode: _code.text.trim(),
          );
        case AccountMode.bind:
          // 绑定用的就是当前这台设备的同步码，不需要先登录。
          if (!config.configured) {
            throw const SyncApiException(
              '这台设备还没连上同步空间。先在上一个页面填同步码或扫码，再回来绑定。',
            );
          }
          // 邮箱是以后忘记密码唯一的找回途径，绑定账号时也要求先填好。
          if (email.isEmpty) {
            throw const SyncApiException(
              '绑定账号也要填邮箱：以后忘记密码靠它找回',
            );
          }
          if (!_looksLikeEmail(email)) {
            throw const SyncApiException('邮箱格式不对');
          }
          client = _newClient(baseUrl, config.token);
          session = await client.bindAccount(
            username: identifier,
            password: password,
            deviceId: deviceId,
            deviceName: deviceName,
          );
      }

      // 登录 / 注册 = 切到该账号自己的空间；绑定账号 = 把当前空间原地
      // 升级成账号空间（同步码时代的数据继续用，不搬库）。
      //
      // 顺序很重要：先确定目标空间、把 token 写进**目标空间**的配置，最后才
      // 切空间。反过来写的话 token 会落在旧空间的 key 上，切过去就成了未登录。
      final prefs = ref.read(sharedPreferencesProvider);
      final spaceStore = SpaceStore(prefs);
      final Space target;
      // 第一次在这台设备登录这个账号 = 它的空间是新建的，里面一定没数据；
      // 只有这种时候才值得问「本机数据要不要带进来」，老账号不重复打扰。
      var firstLogin = false;
      if (_mode == AccountMode.bind &&
          ref.read(activeSpaceProvider).isLocal) {
        target = await spaceStore.promoteLocalToAccount(session.username);
      } else {
        final existing = spaceStore.findAccount(session.username);
        firstLogin = existing == null;
        target = existing ?? await spaceStore.ensureAccount(session.username);
      }
      final targetStore = SyncStore(prefs, space: target);
      await targetStore.saveEndpoint(baseUrl: baseUrl, token: session.token);
      await targetStore.saveDeviceName(deviceName);
      await targetStore.saveAccountName(session.username);
      // 加密空间：把这次解出来的 DEK 存进这个账号的空间，之后的同步都靠它。
      // 没有钥匙的两种情况都要说清楚：没开加密（正常），或者服务端说加密了
      // 但本机拿不到密钥（邮箱重置后的新设备，需要另一台设备帮忙重包）。
      if (session.dekBase64.isNotEmpty) {
        await targetStore.saveCipher(
          dekBase64: session.dekBase64,
          kdfSalt: session.kdfSalt,
          kdfIterations: session.kdfIterations,
        );
        await targetStore.saveRemoteE2ee(true);
      } else if (session.e2ee) {
        // 云端是密文，但这台设备没拿到钥匙：登录照常进行，界面会提示
        // 「已加密，未解锁」，同步时会明确报错而不是假装成功。
        await targetStore.saveRemoteE2ee(true);
      } else {
        await targetStore.clearCipher();
      }
      // 新账号空间是空的：先问一句「本机的数据要不要带进来」。
      // 不带的话登录后首页就是空的，很容易被当成数据丢了。
      if (firstLogin) {
        await _offerBringLocalData(target);
      }
      await ref.read(activeSpaceProvider.notifier).switchTo(target);
      await ref.read(syncControllerProvider.notifier).refresh();

      // 存量明文账号在登录这一步无感升级到加密：新注册账号在注册时就已经
      // 建好 DEK（见 SyncClient.register），只有老账号的云端还是明文。
      // 登录刚好手上有密码，用它现算一把 DEK 包好上行，再把本地数据全量
      // 重推成密文。
      //
      // 和 syncNow 一起放进 unawaited：包 DEK 要跑 10 万次 PBKDF2，加上
      // 网络往返，低端机可能要几秒。账号已经建好/登进来了，不该让用户卡在
      // 登录页等这些 —— 迁移在后台静默完成，不弹窗、不询问。顺序仍是先加密
      // 再同步（迁移失败也照常同步），失败下次登录再试。
      //
      // **必须在 unawaited 之前把依赖取出来**：登录成功后本页会 pop，widget
      // 随之 dispose；后台任务在 await 之后再去 `ref.read` / 碰 `_baseUrl`
      // 都会失败（`_baseUrl` 控制器已被 dispose）。下面只捕获实例，不碰 ref。
      final service = ref.read(syncServiceProvider);
      final attachments = ref.read(attachmentSyncProvider);
      final controller = ref.read(syncControllerProvider.notifier);
      unawaited(() async {
        if (!session.e2ee) {
          await _ensureEncryption(
            targetStore: targetStore,
            baseUrl: baseUrl,
            password: password,
            token: session.token,
            service: service,
            attachments: attachments,
          );
        }
        await controller.syncNow();
      }());

      // 绑定账号时邮箱已经填了，这里立刻发码验证：邮箱是忘记密码唯一的
      // 找回途径，能验证就别留到以后。
      if (_mode == AccountMode.bind && email.isNotEmpty) {
        // 上面那个 client 是凭旧同步码创建的；绑定后换来的 token 才是
        // 这台设备以后该用的。不换成它就去发验证码，服务端会回 401。
        client.close();
        client = _newClient(baseUrl, session.token);
        final verified = await _verifyNewEmail(client, email);
        if (!verified && mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                '账号绑好了，但邮箱还没验证；忘记密码就找不回了，请到「账号安全」里补绑',
              ),
            ),
          );
        }
      }

      if (!mounted) return;
      Navigator.of(context).pop(true);
    } on SyncApiException catch (error) {
      if (!mounted) return;
      setState(() => _error = error.message);
    } catch (error) {
      if (!mounted) return;
      setState(() => _error = '操作失败：$error');
    } finally {
      client?.close();
      if (mounted) setState(() => _busy = false);
    }
  }

  /// 让存量明文账号在登录时无感升级到端到端加密。
  ///
  /// 新注册账号的 DEK 在注册时已经建好，不会走到这里；只有老账号的云端
  /// 还是明文。登录这一步手上刚好有密码 —— 包 DEK 的 KEK 就从它派生，
  /// 服务端会用 verifier 核对，密码错就拒绝，不会包出一把打不开的钥匙。
  ///
  /// 这是一次性迁移：开启后把本地所有行、所有图片标记重推成密文。过程是
  /// 静默的，不弹窗也不询问 —— 用户不需要知道「数据加密」这个词。失败
  /// （网络断了、服务端是老部署不支持 kdf）就保持明文、下次登录再试，
  /// 绝不阻断登录本身。
  /// 参数里的 [service] / [attachments] / [baseUrl] 都由调用方在页面还活着时
  /// 取好传进来 —— 这个方法在登录页 pop 之后才跑完，那时不能再碰 `ref` 或
  /// `_baseUrl` 控制器。
  Future<void> _ensureEncryption({
    required SyncStore targetStore,
    required String baseUrl,
    required String password,
    required String token,
    required SyncService service,
    required AttachmentSync attachments,
  }) async {
    final client = _newClient(baseUrl, token);
    try {
      final material = await client.enableEncryption(password: password);
      await targetStore.saveCipher(
        dekBase64: material.dekBase64,
        kdfSalt: material.kdfSalt,
        kdfIterations: material.kdfIterations,
      );
      await targetStore.saveRemoteE2ee(true);
      await service.requeueAllRows();
      await attachments.requeueAll();
    } on SyncApiException {
      // 老服务端没有 /account/kdf，没有加密能力：保持明文，这是能做的最好结果。
    } catch (_) {
      // 网络抖动等：下次登录再试。绝不因迁移失败把人挡在门外。
    } finally {
      client.close();
    }
  }

  /// 登录到一个还空着的账号空间时，先问一句「本机的数据要不要带进来」。
  ///
  /// 这个账号有没有云同步权限都问：没开通只是不能上传，本地数据照样能搬；
  /// 不搬也不会丢，本机空间一直留着。没这一步的话，登录后首页是空的，
  /// 用户很容易以为登录把数据弄丢了。
  Future<void> _offerBringLocalData(Space target) async {
    final prefs = ref.read(sharedPreferencesProvider);
    final spaceStore = SpaceStore(prefs);
    final local = spaceStore.loadAll().firstWhere(
          (space) => space.isLocal,
          orElse: SpaceStore.defaultLocal,
        );
    if (local.id == target.id) return;

    AppDatabase? targetDb;
    AppDatabase? localDb;
    var closeTarget = false;
    var closeLocal = false;
    try {
      final AppDatabase localHandle;
      if (ref.read(activeSpaceProvider).id == local.id) {
        localHandle = ref.read(databaseProvider);
      } else {
        localHandle = AppDatabase(name: local.dbName);
        localDb = localHandle;
        closeLocal = true;
      }
      // 本机一条都没有就别打扰。先判断它，也把「打开账号库」挡在后面：
      // 没有东西可搬时，根本不需要碰目标库。
      if ((await localHandle.select(localHandle.tasks).get()).isEmpty) return;

      targetDb = AppDatabase(name: target.dbName);
      closeTarget = true;
      final transfer = SpaceTransfer(
        source: local,
        sourceDb: localHandle,
        target: target,
        targetDb: targetDb,
      );
      final preview = await transfer.preview();
      if (!mounted || !preview.hasSourceData) return;

      final choice = await showSpaceTransferDialog(
        context,
        preview,
        title: '这个账号还没有数据',
        // 登录时不给「清空本机」的选项：还没看到账号里的东西，
        // 先别让用户一键清掉本机那份。
        allowClear: false,
      );
      if (!choice.confirmed || !mounted) return;

      final result = await transfer.run(clearSource: choice.clearSource);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(result.describe())),
      );
    } catch (_) {
      // 搬家失败不该拦住登录：登录本身已经成功了，本机数据也还在。
    } finally {
      if (closeLocal) await localDb?.close();
      if (closeTarget) await targetDb?.close();
    }
  }

  // ---------------------------------------------------------------- 注册

  /// 注册页「发送验证码」：只往邮箱发 6 位码。
  ///
  /// 不建账号、不动同步空间 —— 邮箱验证只是确认「这个邮箱是用户的」。
  /// 真正建号在 [_submit] 里，服务端核过验证码才创建账号并顺手绑上邮箱。
  Future<void> _sendCode() async {
    if (_busy || _countdown > 0) return;

    final email = _email.text.trim();
    if (email.isEmpty) {
      setState(() => _error = '先填邮箱');
      return;
    }
    if (!_looksLikeEmail(email)) {
      setState(() => _error = '邮箱格式不对');
      return;
    }

    setState(() {
      _busy = true;
      _error = null;
    });
    SyncClient? client;
    try {
      client = _newClient(_requireBaseUrl(), '');
      await client.sendSignupCode(email);
      if (!mounted) return;
      setState(() {
        _codeSentEmail = email;
        _countdown = 60;
      });
      _startCountdown();
      _toast('验证码已发到 $email');
    } on SyncApiException catch (error) {
      if (!mounted) return;
      setState(() => _error = error.message);
    } catch (error) {
      if (!mounted) return;
      setState(() => _error = '操作失败：$error');
    } finally {
      client?.close();
      if (mounted) setState(() => _busy = false);
    }
  }

  /// 这次登录 / 注册要打哪台服务器。
  ///
  /// 优先级：用户这次填的 > 外面传进来的 > 官方。官方兜底意味着这里
  /// 永远不会抛「请先填写服务地址」—— 地址对普通用户是不可见的配置。
  String _requireBaseUrl() {
    final typed = _baseUrl.text.trim();
    final fallback = typed.isNotEmpty
        ? typed
        : (widget.baseUrl.trim().isNotEmpty
            ? widget.baseUrl.trim()
            : kOfficialServerUrl);
    return SyncStore.normalizeBaseUrl(fallback);
  }

  bool _looksLikeEmail(String email) =>
      RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(email);

  /// 和服务端 `USERNAME_RE` 保持同一套规则：3–32 位小写字母、数字、下划线。
  ///
  /// 这条规则顺带保证了「用户名不可能含 @」——所以登录时含 @ 的输入
  /// 只可能是邮箱，不会出现两种标识撞在一起的情况。
  static final RegExp _usernamePattern = RegExp(r'^[a-z0-9_]{3,32}$');

  void _validateRegisterForm() {
    final username = _username.text.trim().toLowerCase();
    if (username.length < 3) {
      throw const SyncApiException('用户名至少 3 位');
    }
    // 用户很容易把邮箱填进「用户名」这一栏。服务端会拒绝，但报的是
    // 「只能用字母、数字和下划线」，用户未必反应过来该填到下面。
    // 这里直接指出该去哪儿，省一轮试错。
    if (username.contains('@')) {
      throw const SyncApiException('用户名不能带 @；邮箱请填到下面的「邮箱」一栏');
    }
    if (!_usernamePattern.hasMatch(username)) {
      throw const SyncApiException('用户名只能用字母、数字和下划线（3–32 位）');
    }
    if (_password.text.length < 8) {
      throw const SyncApiException('密码至少 8 位');
    }
    if (_password.text != _confirm.text) {
      throw const SyncApiException('两次输入的密码不一样');
    }
    final email = _email.text.trim();
    if (email.isEmpty) {
      throw const SyncApiException('注册必须绑定邮箱，用它收验证码');
    }
    if (!_looksLikeEmail(email)) {
      throw const SyncApiException('邮箱格式不对');
    }
    if (_codeSentEmail.isEmpty) {
      throw const SyncApiException('先点「发送验证码」');
    }
    if (email.toLowerCase() != _codeSentEmail.toLowerCase()) {
      throw const SyncApiException('邮箱改过了，先重新发送验证码');
    }
    if (_code.text.trim().length != 6) {
      throw const SyncApiException('验证码是 6 位数字');
    }
  }

  void _startCountdown() {
    _codeTimer?.cancel();
    _codeTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      setState(() {
        _countdown -= 1;
        if (_countdown <= 0) {
          _countdown = 0;
          timer.cancel();
        }
      });
    });
  }

  void _toast(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  /// 绑定账号成功后立刻验证邮箱。返回是否验证成功。
  ///
  /// 发信失败（服务端没配 Resend）不算致命：账号已经建好、token 也存了，
  /// 只是这次没验证成，返回 false，调用方会提醒去账号安全页补绑。没有
  /// 恢复码兜底之后，邮箱没绑上就等于少了一条找回后路，所以这里要把话说重。
  Future<bool> _verifyNewEmail(SyncClient client, String email) async {
    try {
      await client.setEmail(email);
    } on SyncApiException catch (error) {
      if (!mounted) return false;
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('邮箱验证码没发出去'),
          content: Text(
            '${error.message}\n\n邮箱没绑上，忘记密码就找不回账号了。'
            '等邮件服务恢复后，到「账号安全」里重新绑定并验证。',
          ),
          actions: [
            FilledButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('知道了'),
            ),
          ],
        ),
      );
      return false;
    }

    final code = await _askEmailCode(email);
    if (code == null) return false;

    try {
      await client.verifyEmail(code);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('邮箱已绑定')),
        );
      }
      return true;
    } on SyncApiException catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('邮箱没验证成功：${error.message}')),
        );
      }
      return false;
    }
  }

  Future<String?> _askEmailCode(String email) async {
    final controller = TextEditingController();
    final code = await showDialog<String>(
      context: context,
      builder: (context) {
        final theme = Theme.of(context);
        return AlertDialog(
          title: const Text('输入邮箱验证码'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '验证码已发到 $email，10 分钟内有效。没收到就看看垃圾箱。',
                style: theme.textTheme.bodySmall?.copyWith(height: 1.5),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: controller,
                keyboardType: TextInputType.number,
                maxLength: 6,
                decoration: const InputDecoration(
                  hintText: '6 位数字',
                  border: OutlineInputBorder(),
                  counterText: '',
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('先不验证'),
            ),
            FilledButton(
              onPressed: () =>
                  Navigator.of(context).pop(controller.text.trim()),
              child: const Text('验证'),
            ),
          ],
        );
      },
    );
    if (code == null || code.isEmpty) return null;
    return code;
  }

  Future<void> _openEmailRecover() async {
    final changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => EmailRecoverPage(baseUrl: _baseUrl.text.trim()),
      ),
    );
    if (changed == true && mounted) Navigator.of(context).pop(true);
  }

  void _switchTo(AccountMode mode) {
    setState(() {
      _mode = mode;
      _error = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isRegister = _mode == AccountMode.register;
    final isBind = _mode == AccountMode.bind;
    final isLogin = _mode == AccountMode.login;
    // 注册和绑定都是「给账号设密码」，一律输两次：一次打错，以后就只能
    // 靠邮箱找回，没必要给自己添麻烦。
    final needsConfirm = isRegister || isBind;

    return Scaffold(
      appBar: AppBar(title: Text(_title)),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
        children: [
          Text(
            _subtitle,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
              height: 1.6,
            ),
          ),
          const SizedBox(height: 20),
          Card(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    isLogin ? '账号或邮箱' : '用户名',
                    style: theme.textTheme.titleSmall,
                  ),
                  const SizedBox(height: 6),
                  TextField(
                    controller: _username,
                    autocorrect: false,
                    enableSuggestions: false,
                    textInputAction: TextInputAction.next,
                    decoration: InputDecoration(
                      // 登录时同一个框收两种标识：填用户名或邮箱都行。
                      // 注册/绑定仍然只建用户名，邮箱走下面单独那一栏。
                      hintText: isLogin
                          ? '用户名，或注册时填的邮箱'
                          : '3–32 位字母、数字或下划线',
                      helperText: isLogin
                          ? '忘了用户名？直接用注册时填的邮箱登录'
                          : '不区分大小写，登录时用同一个',
                      border: const OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Text('密码', style: theme.textTheme.titleSmall),
                  const SizedBox(height: 6),
                  TextField(
                    controller: _password,
                    obscureText: true,
                    autocorrect: false,
                    enableSuggestions: false,
                    textInputAction: needsConfirm
                        ? TextInputAction.next
                        : TextInputAction.done,
                    decoration: InputDecoration(
                      hintText: '至少 8 位',
                      helperText: isRegister
                          ? '建议用一句只有你自己记得的话，比符号堆砌更难猜'
                          : null,
                      border: const OutlineInputBorder(),
                    ),
                  ),
                  if (needsConfirm) ...[
                    const SizedBox(height: 16),
                    Text('再输一次', style: theme.textTheme.titleSmall),
                    const SizedBox(height: 6),
                    TextField(
                      controller: _confirm,
                      obscureText: true,
                      autocorrect: false,
                      enableSuggestions: false,
                      textInputAction: TextInputAction.done,
                      decoration: const InputDecoration(
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ],
                  if (isRegister || isBind) ...[
                    const SizedBox(height: 16),
                    Text('邮箱', style: theme.textTheme.titleSmall),
                    const SizedBox(height: 6),
                    TextField(
                      controller: _email,
                      keyboardType: TextInputType.emailAddress,
                      autocorrect: false,
                      enableSuggestions: false,
                      decoration: InputDecoration(
                        hintText: 'you@example.com',
                        helperText: isRegister
                            ? '忘记密码时靠它找回，请填常用的邮箱'
                            : '绑定账号也要邮箱：以后忘记密码靠它找回',
                        border: const OutlineInputBorder(),
                      ),
                    ),
                  ],
                  if (isRegister) ...[
                    const SizedBox(height: 12),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _code,
                            keyboardType: TextInputType.number,
                            maxLength: 6,
                            decoration: const InputDecoration(
                              hintText: '6 位验证码',
                              border: OutlineInputBorder(),
                              counterText: '',
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        SizedBox(
                          height: 56,
                          child: OutlinedButton(
                            onPressed:
                                _busy || _countdown > 0 ? null : _sendCode,
                            child: Text(_sendCodeLabel),
                          ),
                        ),
                      ],
                    ),
                    if (_codeHint.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Text(
                        _codeHint,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                          height: 1.5,
                        ),
                      ),
                    ],
                  ],
                  const SizedBox(height: 18),
                  _serverTile(theme),
                  if (_error != null) ...[
                    const SizedBox(height: 12),
                    _Notice(text: _error!, color: theme.colorScheme.error),
                  ],
                  const SizedBox(height: 16),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton(
                      onPressed: _busy ? null : _submit,
                      child: _busy
                          ? const SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : Text(_submitLabel),
                    ),
                  ),
                  const SizedBox(height: 6),
                  _switchers(theme),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                Icons.lock_outline,
                size: 16,
                color: theme.colorScheme.onSurfaceVariant,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '登录状态只存在这台设备上。本地任务始终以本机为准，'
                  '退出登录、网络不通都不会删掉已经记下的内容。',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                    height: 1.6,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  /// 「服务器」折叠区。
  ///
  /// 默认就是官方地址，收起来只显示一行「官方服务器 · 不用改」——
  /// 普通用户不需要看见一个 URL 才知道能注册。自己搭了同步服务的人点开，
  /// 把地址换成自己的；填过自建地址的默认展开，让他们一眼看到填的是哪台。
  Widget _serverTile(ThemeData theme) {
    final scheme = theme.colorScheme;
    final official = isOfficialServer(_baseUrl.text);
    return ExpansionTile(
      tilePadding: EdgeInsets.zero,
      childrenPadding: EdgeInsets.zero,
      shape: const Border(),
      collapsedShape: const Border(),
      initiallyExpanded: !official,
      leading: const Icon(Icons.dns_outlined, size: 20),
      title: Text('服务器', style: theme.textTheme.titleSmall),
      subtitle: Text(
        official ? '官方服务器 · 不用改' : '自建：${_baseUrl.text.trim()}',
        style: theme.textTheme.bodySmall?.copyWith(
          color: scheme.onSurfaceVariant,
        ),
      ),
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: Text(
            '默认连官方服务器，注册、登录、开通专业版都在那里完成，不用填地址。'
            '只有自己部署了同步服务，才在下面换成自己的。',
            style: theme.textTheme.bodySmall?.copyWith(
              color: scheme.onSurfaceVariant,
              height: 1.6,
            ),
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _baseUrl,
          keyboardType: TextInputType.url,
          autocorrect: false,
          // 换了地址要立刻更新上面的「官方 / 自建」和「用回官方」按钮。
          onChanged: (_) => setState(() {}),
          decoration: const InputDecoration(
            hintText: 'https://你的服务地址',
            helperText: '留空就用官方服务器；自己填的不用带结尾斜杠',
            border: OutlineInputBorder(),
          ),
        ),
        if (!official)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              onPressed: () =>
                  setState(() => _baseUrl.text = kOfficialServerUrl),
              child: const Text('用回官方服务器'),
            ),
          ),
        const SizedBox(height: 8),
      ],
    );
  }

  Widget _switchers(ThemeData theme) {
    final links = <(String, VoidCallback)>[
      if (_mode == AccountMode.login) ...[
        ('没有账号？注册一个', () => _switchTo(AccountMode.register)),
        // 没有恢复码了：忘记密码只有邮箱验证码这一条路。
        ('忘记密码', _openEmailRecover),
      ],
      if (_mode == AccountMode.register) ...[
        ('已有账号？去登录', () => _switchTo(AccountMode.login)),
      ],
      if (_mode == AccountMode.bind) ...[
        ('先不绑定', () => Navigator.of(context).maybePop()),
      ],
    ];
    if (links.isEmpty) return const SizedBox.shrink();
    return Wrap(
      spacing: 12,
      children: [
        for (final (label, onTap) in links)
          TextButton(
            onPressed: _busy ? null : onTap,
            child: Text(label, style: theme.textTheme.bodySmall),
          ),
      ],
    );
  }
}

/// 一条错误提示。
class _Notice extends StatelessWidget {
  const _Notice({required this.text, required this.color});

  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(Icons.error_outline, size: 18, color: color),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            text,
            style: theme.textTheme.bodySmall?.copyWith(
              color: color,
              height: 1.5,
            ),
          ),
        ),
      ],
    );
  }
}
