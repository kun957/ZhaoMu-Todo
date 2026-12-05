#!/usr/bin/env python3
"""从 lib/core/changelog.dart 生成 GitHub Release 说明。

为什么要有这个脚本：Release 页以前是一条大列表，新功能、优化、修复混在一起，
读者得逐条判断「这条跟我有没有关系」。这里按 ChangeKind 自动分成
「新功能 / 优化 / 修复」三段——空的段落直接省掉，条目直接用 changelog 里的
原句，不再手工加小标题，发版时少一道容易写歪的手工活。

用法（在 todo/ 目录下）：

    python tool/gen_release_notes.py                 # 最新一版 -> docs/release-notes/v<版本>.md
    python tool/gen_release_notes.py -v 0.17.13      # 指定版本
    python tool/gen_release_notes.py --since 0.17.17 # 该版本之后的全部改动合成一篇（发版间隔很多小版本时用）
    python tool/gen_release_notes.py --stdout        # 只打印，不写文件
    python tool/gen_release_notes.py --no-assets     # 不生成「下载」表格
    python tool/gen_release_notes.py --list          # 列出所有版本

生成的正文用 `tool/update_release_notes.py` 同步到 GitHub（默认预览，加 --yes 才写回）。

安装包大小和 SHA-256 会从 dist/ 里的产物现算；产物不在时表格里留「—」，
不会写错数字。脚本只读 changelog.dart 和 dist/，不改任何源码。
"""

from __future__ import annotations

import argparse
import hashlib
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
CHANGELOG_FILE = ROOT / "lib" / "core" / "changelog.dart"
DIST = ROOT / "dist"
# 发布正文放仓库里而不是 dist/：dist 是构建产物区，随时可能被清掉；
# 这些正文是历史快照，要能 git 追溯「某一版的说明当时怎么写的」。
FINAL_DIR = ROOT / "docs" / "release-notes"

# 分组顺序固定：新功能 -> 优化 -> 修复。
GROUP_TITLES = [
    ("feature", "新功能"),
    ("improve", "优化"),
    ("fix", "修复"),
]

# Dart 单引号字符串里会用到的转义。
ESCAPES = {
    "n": "\n",
    "t": "\t",
    "r": "\r",
    "b": "\b",
    "f": "\f",
    "v": "\v",
    "0": "\0",
    "\\": "\\",
    "'": "'",
    '"': '"',
    "$": "$",
}


class ParseError(RuntimeError):
    pass


def skip_ws(src: str, i: int) -> int:
    while i < len(src) and src[i] in " \t\r\n":
        i += 1
    return i


def read_dart_string(src: str, i: int) -> tuple[str, int]:
    """从 i 处的单引号字面量开始读，自动拼接相邻字面量（Dart 的隐式拼接）。"""
    parts: list[str] = []
    while True:
        i = skip_ws(src, i)
        if i >= len(src) or src[i] != "'":
            break
        i += 1
        buf: list[str] = []
        while i < len(src):
            c = src[i]
            if c == "\\":
                i += 1
                if i >= len(src):
                    break
                e = src[i]
                if e == "u":
                    raw = re.match(r"u\{([0-9a-fA-F]+)\}|u([0-9a-fA-F]{4})", src[i:])
                    if raw:
                        code = raw.group(1) or raw.group(2)
                        buf.append(chr(int(code, 16)))
                        i += raw.end()
                        continue
                buf.append(ESCAPES.get(e, e))
                i += 1
            elif c == "'":
                i += 1
                break
            else:
                buf.append(c)
                i += 1
        parts.append("".join(buf))
    if not parts:
        raise ParseError(f"这里应该有个字符串，实际读到 {src[i:i + 40]!r}")
    return "".join(parts), i


def take_block(src: str, start: int, opener: str, closer: str) -> tuple[str, int]:
    """src[start] 是开括号，返回括号内的文本和闭合后的位置（跳过注释和字符串）。"""
    if src[start] != opener:
        raise ParseError(f"期望 {opener!r}，实际 {src[start]!r}")
    depth = 0
    i = start
    while i < len(src):
        c = src[i]
        if c == "'":
            _, i = read_dart_string(src, i)
            continue
        if src.startswith("//", i):
            nl = src.find("\n", i)
            i = len(src) if nl == -1 else nl + 1
            continue
        if src.startswith("/*", i):
            end = src.find("*/", i + 2)
            i = len(src) if end == -1 else end + 2
            continue
        if c == opener:
            depth += 1
        elif c == closer:
            depth -= 1
            if depth == 0:
                return src[start + 1 : i], i + 1
        i += 1
    raise ParseError(f"{opener} 没有闭合")


def field(block: str, name: str) -> str | None:
    m = re.search(rf"\b{name}\s*:", block)
    if not m:
        return None
    value, _ = read_dart_string(block, m.end())
    value = value.strip()
    return value or None


def parse_items(block: str) -> list[tuple[str, str]]:
    m = re.search(r"\bitems\s*:\s*\[", block)
    if not m:
        return []
    inner, _ = take_block(block, m.end() - 1, "[", "]")
    items: list[tuple[str, str]] = []
    pos = 0
    while True:
        m = re.compile(r"ChangeItem\s*\(").search(inner, pos)
        if not m:
            break
        body, pos = take_block(inner, m.end() - 1, "(", ")")
        kind_m = re.search(r"ChangeKind\.(\w+)", body)
        if not kind_m:
            raise ParseError(f"ChangeItem 缺少类型：{body[:60]!r}")
        text, _ = read_dart_string(body, body.index(",", kind_m.end()) + 1)
        items.append((kind_m.group(1), " ".join(text.split())))
    return items


def parse_changelog(path: Path = CHANGELOG_FILE) -> list[dict]:
    src = path.read_text(encoding="utf-8")
    anchor = src.find("kChangelog")
    if anchor == -1:
        raise ParseError("找不到 kChangelog")
    list_start = src.find("[", anchor)
    body, _ = take_block(src, list_start, "[", "]")

    entries: list[dict] = []
    pos = 0
    while True:
        m = re.compile(r"ChangelogEntry\s*\(").search(body, pos)
        if not m:
            break
        block, pos = take_block(body, m.end() - 1, "(", ")")
        version = field(block, "version")
        if not version:
            raise ParseError("有 ChangelogEntry 没写 version")
        entries.append(
            {
                "version": version,
                "date": field(block, "date"),
                "title": field(block, "title") or "",
                "summary": field(block, "summary"),
                "items": parse_items(block),
            }
        )
    if not entries:
        raise ParseError("一条 ChangelogEntry 都没解析到")
    return entries


def find_entry(entries: list[dict], version: str | None) -> dict:
    if version is None:
        return entries[0]
    want = version.lstrip("v")
    for e in entries:
        if e["version"] == want:
            return e
    known = "、".join(e["version"] for e in entries[:8])
    raise SystemExit(f"没有 {want} 这一版；最近几版是：{known}")


def collect_span(entries: list[dict], newest: dict, since: str) -> list[dict]:
    """取 (since, newest] 之间的全部版本，仍然从新到旧。

    发版节奏是「隔很多小版本才发一次」，这种情况下远端那篇 Release 要覆盖
    上次正式版之后的全部改动，而不是只写最新一版。
    """
    want = since.lstrip("v")
    versions = [e["version"] for e in entries]
    if want not in versions:
        raise SystemExit(f"--since 里没有 {want} 这一版；用 --list 看有哪些")
    start = entries.index(newest)
    end = entries.index(next(e for e in entries if e["version"] == want))
    if end < start:
        raise SystemExit(f"--since {want} 比目标版本还新，取不到区间")
    return entries[start:end]


def asset_info(path: Path) -> tuple[str, str]:
    """返回 (人类可读大小, 全大写 SHA-256)。"""
    digest = hashlib.sha256()
    with path.open("rb") as fh:
        for chunk in iter(lambda: fh.read(1 << 20), b""):
            digest.update(chunk)
    size = path.stat().st_size
    mb = size / (1024 * 1024)
    return f"{mb:.1f} MB", digest.hexdigest().upper()


def render(
    entry: dict,
    with_assets: bool = True,
    span: list[dict] | None = None,
    since: str | None = None,
) -> str:
    """生成 Release 正文。

    正文不写一级标题：GitHub 页面顶部已经显示 Release 名称（脚本会提示建议的
    名称），正文里再写一遍版本号是重复的。正文从「一句话概括」+ 分组条目开始。

    [span] 不为空时表示这一篇要覆盖多个版本（见 `--since`）：条目按版本从新到旧
    依次取，同一句话只保留第一次出现的那条。
    """
    version = entry["version"]
    lines: list[str] = []
    if span:
        oldest = span[-1]["version"]
        lines += [
            f"这次隔了 {len(span)} 个版本才发布：这里是 v{oldest} – v{version} 的全部改动，"
            f"上次正式发布是 v{(since or '').lstrip('v')}。",
            "",
        ]
    elif entry["summary"]:
        lines += [" ".join(entry["summary"].split()), ""]

    items: list[tuple[str, str]] = []
    seen: set[str] = set()
    for e in span or [entry]:
        for kind, text in e["items"]:
            flat = " ".join(text.split())
            if flat in seen:
                continue
            seen.add(flat)
            items.append((kind, flat))

    for kind, label in GROUP_TITLES:
        group = [text for k, text in items if k == kind]
        if not group:
            continue
        lines.append(f"## {label}")
        lines.append("")
        lines += [f"- {text}" for text in group]
        lines.append("")

    if not items:
        lines += ["这一版只有小的内部调整，使用上没有变化。", ""]

    if with_assets:
        apk = DIST / f"zhaomu-todo-{version}.apk"
        exe = DIST / f"zhaomu-todo-{version}-windows-setup.exe"
        rows: list[str] = []
        sums: list[str] = []
        for path, label, desc in (
            (apk, f"`zhaomu-todo-{version}.apk`", "Android（arm64，7.0+）"),
            (exe, f"`zhaomu-todo-{version}-windows-setup.exe`", "Windows（64 位，10/11）"),
        ):
            if path.exists():
                size, sha = asset_info(path)
                sums.append(f"{sha}  {path.name}")
            else:
                size = "—"
            rows.append(f"| {desc} | {label} | {size} |")

        lines += [
            "## 下载与安装",
            "",
            "| 平台 | 文件 | 大小 |",
            "|---|---|---|",
            *rows,
            "",
            "覆盖安装会保留任务、笔记和专注记录。",
        ]
        if sums:
            lines += ["", "SHA-256：", "", "```", *sums, "```"]
        lines.append("")

    return "\n".join(lines).rstrip() + "\n"


def main(argv: list[str] | None = None) -> int:
    for stream in (sys.stdout, sys.stderr):
        if hasattr(stream, "reconfigure"):
            stream.reconfigure(encoding="utf-8")

    ap = argparse.ArgumentParser(description="生成分组清晰的 GitHub Release 说明")
    ap.add_argument("-v", "--version", help="版本号，可带 v 前缀；默认最新一版")
    ap.add_argument("-o", "--out", help="输出路径；默认 dist/release-notes-<版本>.md")
    ap.add_argument("--stdout", action="store_true", help="只打印到屏幕，不写文件")
    ap.add_argument("--no-assets", action="store_true", help="不生成下载与校验和段落")
    ap.add_argument("--list", action="store_true", help="列出所有版本后退出")
    ap.add_argument(
        "--since",
        metavar="版本",
        help="把该版本之后（不含）到目标版本的全部改动合成一篇；发版间隔很多小版本时用",
    )
    args = ap.parse_args(argv)

    entries = parse_changelog()
    if args.list:
        for e in entries:
            print(f"v{e['version']}  {e['date']}  {e['title']}")
        return 0

    entry = find_entry(entries, args.version)
    span = collect_span(entries, entry, args.since) if args.since else None
    markdown = render(entry, with_assets=not args.no_assets, span=span, since=args.since)

    if args.stdout:
        print(markdown)
        if span:
            print(
                f"\n[Release 名称建议] v{entry['version']} — …（合并了 {len(span)} 个版本，"
                f"建议用一句话概括这批改动，不要照抄最新小版本的标题）",
                file=sys.stderr,
            )
        else:
            print(f"\n[Release 名称建议] v{entry['version']} — {entry['title']}", file=sys.stderr)
        return 0

    out = Path(args.out) if args.out else FINAL_DIR / f"v{entry['version']}.md"
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_text(markdown, encoding="utf-8", newline="\n")
    rel = out.relative_to(ROOT) if out.is_relative_to(ROOT) else out
    print(f"已生成 {rel}")
    if span:
        print(f"合并了 {len(span)} 个版本（v{span[-1]['version']} – v{span[0]['version']}）")
    print(f"Release 名称建议：v{entry['version']} — {entry['title']}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
