// 官方地址的判定规则：界面上「官方 / 自建」只靠这一个函数分。

import 'package:flutter_test/flutter_test.dart';
import 'package:todo/core/official_server.dart';

void main() {
  test('空串和官方地址的各种写法都算官方', () {
    expect(isOfficialServer(''), isTrue, reason: '没填就是想用默认的');
    expect(isOfficialServer(kOfficialServerUrl), isTrue);
    expect(isOfficialServer('$kOfficialServerUrl/'), isTrue);
    expect(
      isOfficialServer(kOfficialServerUrl.replaceFirst('https://', 'http://')),
      isTrue,
      reason: '协议写错了也还是同一台服务器',
    );
  });

  test('自己的地址不算官方', () {
    expect(isOfficialServer('https://sync.example.com'), isFalse);
    expect(isOfficialServer('http://127.0.0.1:8787'), isFalse);
  });
}
