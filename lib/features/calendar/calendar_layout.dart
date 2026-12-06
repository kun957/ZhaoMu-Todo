import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/theme_controller.dart';

/// 月历是否收起成「一行周条」。
///
/// 全局一份、存在本地偏好里：用户在日历页把整月收起来看当天清单，
/// 下次进来还是上次的样子，不用每次重新收。
///
/// 和「密度」是两件事：密度由可用格高自动推导（见 `month_grid.dart`），
/// 这里只决定月历占多少高度。少一个开关，就少一处「用户不知道该调哪个」。
class CalendarFoldController extends StateNotifier<bool> {
  CalendarFoldController(this._prefs) : super(_prefs.getBool(_key) ?? false);

  final SharedPreferences _prefs;

  /// true = 收起成周条。存布尔值，默认展开——日历页的主要任务仍是「看分布」。
  static const String _key = 'calendar_month_collapsed';

  Future<void> set(bool collapsed) async {
    if (state == collapsed) return;
    state = collapsed;
    await _prefs.setBool(_key, collapsed);
  }

  void toggle() => set(!state);
}

final calendarCollapsedProvider =
    StateNotifierProvider<CalendarFoldController, bool>(
  (ref) => CalendarFoldController(ref.watch(sharedPreferencesProvider)),
);
