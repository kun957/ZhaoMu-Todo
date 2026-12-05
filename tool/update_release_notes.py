#!/usr/bin/env python3
"""把本地写好的 Release 正文同步到 GitHub（只改正文和名称，不动附件）。

正文由 `tool/gen_release_notes.py` 生成（历史版本一次性整理的也放在 docs/release-notes/）。
默认是 dry-run：只打印「会改成什么样」，加 `--yes` 才真的发出去。

用法（在 todo/ 目录下）：

    python tool/update_release_notes.py                 # 预览 docs/release-notes/*.md 要做的改动
    python tool/update_release_notes.py --yes           # 真的写回远端
    python tool/update_release_notes.py --yes --tag v0.17.8
    python tool/update_release_notes.py --yes --proxy http://127.0.0.1:7897

Token 从 `git credential fill` 取（和 git push 用的是同一个）；API 直连即可，
网络慢时再走 Clash 的 HTTP 代理端口。
"""

from __future__ import annotations

import argparse
import json
import subprocess
import sys
import urllib.error
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
NOTES = ROOT / "docs" / "release-notes"
API = "https://api.github.com"
REPO = "kun957/ZhaoMu-Todo"


def github_token() -> str:
    out = subprocess.run(
        ["git", "credential", "fill"],
        input="protocol=https\nhost=github.com\n\n",
        capture_output=True,
        text=True,
        cwd=ROOT,
    ).stdout
    for line in out.splitlines():
        if line.startswith("password="):
            return line[len("password=") :].strip()
    raise SystemExit("拿不到 GitHub token（git credential fill 没有返回 password）")


def opener_for(proxy: str | None):
    # 不给代理时强制直连，避免环境里的 HTTP_PROXY 把请求带偏。
    handler = urllib.request.ProxyHandler({"http": proxy, "https": proxy} if proxy else {})
    return urllib.request.build_opener(handler)


def call(opener, method: str, path: str, token: str, payload: dict | None = None):
    data = None
    headers = {
        "Authorization": f"token {token}",
        "Accept": "application/vnd.github+json",
        "User-Agent": "zhaomu-release-notes",
    }
    if payload is not None:
        data = json.dumps(payload, ensure_ascii=False).encode("utf-8")
        headers["Content-Type"] = "application/json; charset=utf-8"
    req = urllib.request.Request(f"{API}{path}", data=data, headers=headers, method=method)
    try:
        with opener.open(req, timeout=120) as resp:
            raw = resp.read()
    except urllib.error.HTTPError as exc:
        detail = exc.read().decode("utf-8", "replace")[:400]
        raise SystemExit(f"{method} {path} 失败：HTTP {exc.code} {detail}") from None
    return json.loads(raw) if raw else None


def release_titles() -> dict[str, str]:
    """版本号 -> 建议的 Release 名称（vX.Y.Z — 标题）。"""
    sys.path.insert(0, str(ROOT / "tool"))
    import gen_release_notes as gen  # noqa: WPS433

    return {e["version"]: f"v{e['version']} — {e['title']}" for e in gen.parse_changelog()}


def main(argv: list[str] | None = None) -> int:
    for stream in (sys.stdout, sys.stderr):
        if hasattr(stream, "reconfigure"):
            stream.reconfigure(encoding="utf-8")

    ap = argparse.ArgumentParser(description="同步 Release 正文到 GitHub")
    ap.add_argument("--tag", action="append", help="只处理这些 tag，可重复；默认处理 docs/release-notes/*.md 全部")
    ap.add_argument("--dir", default=str(NOTES), help="正文目录，默认 docs/release-notes")
    ap.add_argument("--yes", action="store_true", help="真的写回远端（不加就是预览）")
    ap.add_argument("--proxy", help="HTTP 代理，例如 http://127.0.0.1:7897")
    ap.add_argument("--no-rename", action="store_true", help="只改正文，不动 Release 名称")
    args = ap.parse_args(argv)

    body_dir = Path(args.dir)
    if not body_dir.is_absolute():
        body_dir = ROOT / body_dir
    files = sorted(body_dir.glob("*.md"))
    if args.tag:
        wanted = {t if t.startswith("v") else f"v{t}" for t in args.tag}
        files = [f for f in files if f.stem in wanted]
    if not files:
        raise SystemExit(f"{body_dir} 里没有要同步的正文")

    token = github_token()
    opener = opener_for(args.proxy)
    releases = call(opener, "GET", f"/repos/{REPO}/releases?per_page=100", token)
    by_tag = {r["tag_name"]: r for r in releases}
    titles = release_titles()

    changed = skipped = missing = 0
    for path in files:
        tag = path.stem
        rel = by_tag.get(tag)
        if rel is None:
            print(f"[跳过] {tag}：远端没有这个 Release")
            missing += 1
            continue
        body = path.read_text(encoding="utf-8")
        payload: dict[str, str] = {}
        if not args.no_rename:
            name = titles.get(tag.lstrip("v"))
            if name and name != rel["name"]:
                payload["name"] = name
        if body != (rel["body"] or ""):
            payload["body"] = body
        if not payload:
            print(f"[未变] {tag}")
            skipped += 1
            continue

        print(f"[{'写回' if args.yes else '预览'}] {tag}")
        if "name" in payload:
            print(f"  名称：{rel['name']!r} -> {payload['name']!r}")
        if "body" in payload:
            print(f"  正文：{len(rel['body'] or '')} 字符 -> {len(body)} 字符")
        if args.yes:
            call(opener, "PATCH", f"/repos/{REPO}/releases/{rel['id']}", token, payload)
            print(f"  已更新：{rel['html_url']}")
        changed += 1

    verb = "已更新" if args.yes else "待更新（加 --yes 才会写回）"
    print(f"\n共 {len(files)} 个：{verb} {changed} 个，未变 {skipped} 个，缺 Release {missing} 个")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
