#!/usr/bin/env python3
"""检查 git 跟踪的 Markdown 中，指向仓库内的相对链接目标是否存在。

范围：`git ls-files` 列出的 *.md（可用 --root 指定仓库根）。
跳过：带协议的链接（http:、https:、mailto: 等）、纯锚点（#...）、协议相对链接（//...）。
支持：[text](path)、![alt](path)、[text](<path with spaces>)、[text](path "title")、
      引用式定义 [label]: path，以及目标后的 #anchor / ?query（检查时去掉）。
围栏代码块（``` 或 ~~~）内的内容不检查。
目标按链接所在文件的目录解析；以 / 开头的目标按仓库根解析。

退出码：0 全部存在；1 有缺失目标；2 无法列出 git 跟踪文件。
"""
from __future__ import annotations

import argparse
import re
import subprocess
import sys
from pathlib import Path
from urllib.parse import unquote, urlsplit

FENCE_RE = re.compile(r"^\s{0,3}(`{3,}|~{3,})")
INLINE_RE = re.compile(
    r"!?\[[^\]]*\]\(\s*(<[^>\n]*>|(?:\\.|[^\s()\\]|\([^\s()]*\))+)"
    r"(?:\s+(?:\"[^\"]*\"|'[^']*'|\([^)]*\)))?\s*\)"
)
REFDEF_RE = re.compile(r"^\s{0,3}\[[^\]]+\]:\s*(<[^>\n]*>|\S+)")
SCHEME_RE = re.compile(r"^[A-Za-z][A-Za-z0-9+.\-]*:")


def tracked_markdown(root: Path) -> list[str]:
    out = subprocess.run(
        ["git", "-C", str(root), "ls-files", "-z", "--", "*.md", "*.markdown"],
        check=True, capture_output=True,
    ).stdout
    return sorted(p for p in out.decode("utf-8").split("\0") if p)


def iter_links(text: str):
    fence = None
    for lineno, line in enumerate(text.splitlines(), 1):
        m = FENCE_RE.match(line)
        if m:
            marker = m.group(1)[0]
            if fence is None:
                fence = marker
            elif fence == marker:
                fence = None
            continue
        if fence is not None:
            continue
        ref = REFDEF_RE.match(line)
        if ref:
            yield lineno, ref.group(1)
        for m in INLINE_RE.finditer(line):
            yield lineno, m.group(1)


def normalize(dest: str) -> str | None:
    dest = dest.strip()
    if dest.startswith("<") and dest.endswith(">"):
        dest = dest[1:-1].strip()
    if not dest or dest.startswith("#") or dest.startswith("//"):
        return None
    if SCHEME_RE.match(dest):
        return None
    parts = urlsplit(dest)
    path = unquote(parts.path)
    return path or None


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--root", default=".", help="仓库根目录（默认当前目录）")
    args = ap.parse_args()
    root = Path(args.root).resolve()
    try:
        files = tracked_markdown(root)
    except (subprocess.CalledProcessError, FileNotFoundError) as exc:
        print(f"error: cannot list tracked markdown files: {exc}", file=sys.stderr)
        return 2

    checked = 0
    missing: list[str] = []
    for rel in files:
        md = root / rel
        if not md.is_file():
            continue  # 已删除但未暂存的文件
        text = md.read_text(encoding="utf-8")
        for lineno, raw in iter_links(text):
            target = normalize(raw)
            if target is None:
                continue
            base = root if target.startswith("/") else md.parent
            resolved = (base / target.lstrip("/")).resolve()
            checked += 1
            try:
                resolved.relative_to(root)
                inside = True
            except ValueError:
                inside = False
            if not inside or not resolved.exists():
                why = "outside repo" if not inside else "missing"
                missing.append(f"{rel}:{lineno}: {raw}  [{why}]")

    for item in missing:
        print(f"BROKEN {item}")
    print(
        f"checked {checked} repository-relative link(s) in {len(files)} tracked markdown file(s); "
        f"{len(missing)} broken"
    )
    return 1 if missing else 0


if __name__ == "__main__":
    sys.exit(main())
