"""生成 lib/core/lunar_calendar.dart 里的两张农历字符表（可重复运行）。

农历换算在 App 里只查表、不做位运算，所以数据必须离线算好：
  python tool/gen_lunar.py

编码规则（1900–2100 年，每年 17 位）：
  低 4 位            = 闰月月份（0 = 不闰）
  bit4..bit15        = 正月..十二月是否大月（正月在 bit15，即 0x8000）
  bit16              = 闰月是否大月

生成结果写回 lunar_calendar.dart 中 `_monthLenSeq` / `_leapMonthSeq` 两段字符串。
"""

import re
import sys
from datetime import date

W = 0x8000
LEAP_CHARS = '0123456789ab'

# 1900–2100 年逐年农历编码（与《通用万年历》一致）
YEAR_INFO = [
    0x04bd8, 0x04ae0, 0x0a570, 0x054d5, 0x0d260, 0x0d950, 0x16554, 0x056a0,
    0x09ad0, 0x055d2, 0x04ae0, 0x0a5b6, 0x0a4d0, 0x0d250, 0x1d255, 0x0b540,
    0x0d6a0, 0x0ada2, 0x095b0, 0x14977, 0x04970, 0x0a4b0, 0x0b4b5, 0x06a50,
    0x06d40, 0x1ab54, 0x02b60, 0x09570, 0x052f2, 0x04970, 0x06566, 0x0d4a0,
    0x0ea50, 0x16a95, 0x05ad0, 0x02b60, 0x186e3, 0x092e0, 0x1c8d7, 0x0c950,
    0x0d4a0, 0x1d8a6, 0x0b550, 0x056a0, 0x1a5b4, 0x025d0, 0x092d0, 0x0d2b2,
    0x0a950, 0x0b557, 0x06ca0, 0x0b550, 0x15355, 0x04da0, 0x0a5b0, 0x14573,
    0x052b0, 0x0a9a8, 0x0e950, 0x06aa0, 0x0aea6, 0x0ab50, 0x04b60, 0x0aae4,
    0x0a570, 0x05260, 0x0f263, 0x0d950, 0x05b57, 0x056a0, 0x096d0, 0x04dd5,
    0x04ad0, 0x0a4d0, 0x0d4d4, 0x0d250, 0x0d558, 0x0b540, 0x0b6a0, 0x195a6,
    0x095b0, 0x049b0, 0x0a974, 0x0a4b0, 0x0b27a, 0x06a50, 0x06d40, 0x0af46,
    0x0ab60, 0x09570, 0x04af5, 0x04970, 0x064b0, 0x074a3, 0x0ea50, 0x06b58,
    0x055c0, 0x0ab60, 0x096d5, 0x092e0, 0x0c960, 0x0d954, 0x0d4a0, 0x0da50,
    0x07552, 0x056a0, 0x0abb7, 0x025d0, 0x092d0, 0x0cab5, 0x0a950, 0x0b4a0,
    0x0baa4, 0x0ad50, 0x055d9, 0x04ba0, 0x0a5b0, 0x15176, 0x052b0, 0x0a930,
    0x07954, 0x06aa0, 0x0ad50, 0x05b52, 0x04b60, 0x0a6e6, 0x0a4e0, 0x0d260,
    0x0ea65, 0x0d530, 0x05aa0, 0x076a3, 0x096d0, 0x04afb, 0x04ad0, 0x0a4d0,
    0x1d0b6, 0x0d250, 0x0d520, 0x0dd45, 0x0b5a0, 0x056d0, 0x055b2, 0x049b0,
    0x0a577, 0x0a4b0, 0x0aa50, 0x1b255, 0x06d20, 0x0ada0, 0x14b63, 0x09370,
    0x049f8, 0x04970, 0x064b0, 0x168a6, 0x0ea50, 0x06b20, 0x1a6c4, 0x0aae0,
    0x0a2e0, 0x0d2e3, 0x0c960, 0x0d557, 0x0d4a0, 0x0da50, 0x05d55, 0x056a0,
    0x0a6d0, 0x055d4, 0x052d0, 0x0a9b8, 0x0a950, 0x0b4a0, 0x0b6a6, 0x0ad50,
    0x055a0, 0x0aba4, 0x0a5b0, 0x052b0, 0x0b273, 0x06930, 0x07337, 0x06aa0,
    0x0ad50, 0x14b55, 0x04b60, 0x0a570, 0x054e4, 0x0d160, 0x0e968, 0x0d520,
    0x0daa0, 0x16aa6, 0x056d0, 0x04ae0, 0x0a9d4, 0x0a2d0, 0x0d150, 0x0f252,
    0x0d520,
]
assert len(YEAR_INFO) == 201


def month_lengths(info):
    return [30 if info & (W >> m) else 29 for m in range(12)]


def leap_month_of(info):
    return info & 0xF


def leap_days(info):
    return 0 if leap_month_of(info) == 0 else (30 if info & 0x10000 else 29)


def year_days(info):
    return sum(month_lengths(info)) + leap_days(info)


def lunar_of(d):
    off = (d - date(1900, 1, 31)).days
    y = 0
    while off >= year_days(YEAR_INFO[y]):
        off -= year_days(YEAR_INFO[y])
        y += 1
        if y >= len(YEAR_INFO):
            return None
    info = YEAR_INFO[y]
    lens = month_lengths(info)
    lm = leap_month_of(info)
    month, in_leap = 1, False
    while month <= 12:
        length = leap_days(info) if in_leap else lens[month - 1]
        if off < length:
            break
        off -= length
        if in_leap:
            in_leap, month = False, month + 1
        elif lm and month == lm:
            in_leap = True
        else:
            month += 1
    return (1900 + y, month, off + 1, in_leap)


# 自检：这些日期必须与公开万年历一致
CHECKS = [
    (date(2026, 2, 17), (1, 1, False), '2026 春节'),
    (date(2025, 1, 29), (1, 1, False), '2025 春节'),
    (date(2024, 2, 10), (1, 1, False), '2024 春节'),
    (date(2026, 9, 25), (8, 15, False), '2026 中秋'),
    (date(2025, 10, 6), (8, 15, False), '2025 中秋'),
    (date(2026, 6, 19), (5, 5, False), '2026 端午'),
    (date(2025, 7, 25), (6, 1, True), '2025 闰六月初一'),
    (date(2025, 8, 23), (7, 1, False), '2025 七月初一'),
    (date(1900, 1, 31), (1, 1, False), '1900 起点'),
]

ms, ls = [], []
for info in YEAR_INFO:
    lens = month_lengths(info)
    lens.append(leap_days(info))
    ms.append(''.join('1' if v == 30 else '0' for v in lens))
    ls.append(LEAP_CHARS[leap_month_of(info)])
ms, ls = ''.join(ms), ''.join(ls)
assert len(ms) == 201 * 13
assert len(ls) == 201

fail = 0
for d, want, label in CHECKS:
    got = lunar_of(d)
    got_t = (got[1], got[2], got[3])
    if got_t != want:
        print(f'BAD {label} {d} -> {got}')
        fail += 1
if fail:
    sys.exit(f'自检失败 {fail} 条，未写入文件')


def dart_const(name, doc, s, width=76):
    lines = [doc, f'const String {name} =']
    for k in range(0, len(s), width):
        chunk = s[k:k + width]
        lines.append(f"    '{chunk}'" + (';' if k + width >= len(s) else ''))
    return '\n'.join(lines)


path = 'lib/core/lunar_calendar.dart'
src = open(path, encoding='utf-8').read()

month_doc = (
    '/// 1900–2100 年每年 13 个字符的月长序列（正月..十二月 + 闰月）。\n'
    '///\n'
    "/// * '1' = 30 天，'0' = 29 天；\n"
    '/// * 无闰月的年份，第 13 个字符不会被读取。'
)
leap_doc = (
    '/// 1900–2100 年每年闰哪个月（1 个字符，0 表示不闰）。\n'
    '///\n'
    "/// 闰十月/十一月用 'a'/'b' 表示，避免占两个字符。"
)

new_month = dart_const('_monthLenSeq', month_doc, ms)
new_leap = dart_const('_leapMonthSeq', leap_doc, ls)

start = src.index('/// 1900–2100 年每年 13 个字符的月长序列')
end = src.index('\n', src.rindex("';")) + 1
# 用两张新表整体替换尾部数据区
head = src[:start]
open(path, 'w', encoding='utf-8', newline='\n').write(
    head + new_month + '\n\n' + new_leap + '\n'
)
print(f'OK: 已写入 {path}（月长表 {len(ms)} 字符，闰月表 {len(ls)} 字符）')
