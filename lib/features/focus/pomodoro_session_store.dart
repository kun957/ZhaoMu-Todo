import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'pomodoro_engine.dart';

/// 进行中（running / paused）的番茄专注快照。
///
/// 番茄钟的倒计时以绝对结束时间 [endsAtMs] 为准，不依赖 App 进程：
/// 杀掉后台、手机重启、到点后重新打开，都能按这份快照还原或补结算。
class PomodoroSessionSnapshot {
  const PomodoroSessionSnapshot({
    required this.phase,
    required this.status,
    required this.totalMs,
    required this.remainingMs,
    required this.preset,
    this.endsAtMs,
    this.linkedTaskId,
  });

  final PomodoroPhase phase;
  final PomodoroStatus status;
  final Duration totalMs;
  final Duration remainingMs;
  final PomodoroPreset preset;

  /// 仅 running 时有值；暂停时用 [remainingMs]。
  final int? endsAtMs;
  final String? linkedTaskId;

  Map<String, dynamic> toJson() => {
        'phase': phase.name,
        'status': status.name,
        'totalMs': totalMs.inMilliseconds,
        'remainingMs': remainingMs.inMilliseconds,
        'endsAtMs': endsAtMs,
        'presetFocus': preset.focusMinutes,
        'presetBreak': preset.breakMinutes,
        'linkedTaskId': linkedTaskId,
      };

  /// 读出来的数据可能来自旧版本或被改过，逐项校验，坏数据当作没有会话。
  static PomodoroSessionSnapshot? fromJson(Object? raw) {
    if (raw is! String || raw.isEmpty) return null;
    final Object? map;
    try {
      map = jsonDecode(raw);
    } catch (_) {
      return null;
    }
    if (map is! Map<String, dynamic>) return null;

    final phaseName = map['phase'];
    final statusName = map['status'];
    if (phaseName != 'focus' && phaseName != 'shortBreak') return null;
    if (statusName != 'running' && statusName != 'paused') return null;

    final total = map['totalMs'];
    final remaining = map['remainingMs'];
    if (total is! num || total <= 0) return null;
    if (remaining is! num || remaining < 0) return null;

    final endsAt = map['endsAtMs'];
    if (statusName == 'running' && endsAt is! num) return null;

    final focus = map['presetFocus'];
    final breakMinutes = map['presetBreak'];
    final focusMinutes = focus is num
        ? PomodoroPreset.clampFocusMinutes(focus)
        : PomodoroPreset.fallback.focusMinutes;
    final preset = breakMinutes is num && breakMinutes > 0
        ? PomodoroPreset(
            focusMinutes: focusMinutes,
            breakMinutes: breakMinutes.round(),
          )
        : PomodoroPreset().copyWithFocusMinutes(focusMinutes);

    final linked = map['linkedTaskId'];
    return PomodoroSessionSnapshot(
      phase: phaseName == 'focus' ? PomodoroPhase.focus : PomodoroPhase.shortBreak,
      status:
          statusName == 'running' ? PomodoroStatus.running : PomodoroStatus.paused,
      totalMs: Duration(milliseconds: total.round()),
      remainingMs: Duration(milliseconds: remaining.round()),
      endsAtMs: endsAt is num ? endsAt.round() : null,
      preset: preset,
      linkedTaskId: linked is String && linked.isNotEmpty ? linked : null,
    );
  }
}

/// 番茄专注会话的本地持久化：SharedPreferences 同步可读，构造 Controller 时
/// 就能立刻恢复，不会出现「先闪一下空闲再跳回倒计时」。
class PomodoroSessionStore {
  const PomodoroSessionStore(this._prefs);

  static const String sessionKey = 'pomodoro_active_session_v1';
  static const String linkedTaskKey = 'pomodoro_linked_task_v1';

  final SharedPreferences _prefs;

  PomodoroSessionSnapshot? readSession() =>
      PomodoroSessionSnapshot.fromJson(_prefs.getString(sessionKey));

  /// 是否还有未结束的番茄专注（运行中且未到点，或暂停中）。
  bool hasUnfinishedSession(DateTime now) {
    final snapshot = readSession();
    if (snapshot == null) return false;
    if (snapshot.status == PomodoroStatus.paused) return true;
    final endsAt = snapshot.endsAtMs;
    return endsAt != null && endsAt > now.millisecondsSinceEpoch;
  }

  Future<void> writeSession(PomodoroSessionSnapshot snapshot) =>
      _prefs.setString(sessionKey, jsonEncode(snapshot.toJson()));

  Future<void> clearSession() => _prefs.remove(sessionKey);

  String? readLinkedTaskId() {
    final id = _prefs.getString(linkedTaskKey);
    return id == null || id.isEmpty ? null : id;
  }

  Future<void> writeLinkedTaskId(String? id) async {
    if (id == null || id.isEmpty) {
      await _prefs.remove(linkedTaskKey);
    } else {
      await _prefs.setString(linkedTaskKey, id);
    }
  }
}
