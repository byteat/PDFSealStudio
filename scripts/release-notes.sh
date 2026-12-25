#!/bin/bash
# 从合并说明 RELEASE_NOTES.md 提取指定版本的一节。
#
# 用法：./scripts/release-notes.sh <版本号> [说明文件]
# 输出：该版本从标题行到下一个版本标题之前的全部内容，写到 stdout。
#
# 版本号取自 MARKETING_VERSION（如 1.4），标题行形如「# 1.4 — What's New / 更新说明」。
# 输出的 release 正文标题只保留说明（「## What's New / 更新说明」），不带版本号：
# GitHub Release 标题只写版本号，版本号不重复进正文标题。

set -euo pipefail

V="${1:?用法: release-notes.sh <版本号> [说明文件]}"
SRC="${2:-RELEASE_NOTES.md}"

[ -f "$SRC" ] || { echo "找不到说明文件: $SRC" >&2; exit 1; }

python3 - "$V" "$SRC" <<'PY'
import re
import sys

version, path = sys.argv[1], sys.argv[2]
lines = open(path, encoding="utf-8").read().splitlines()

head = re.compile(r"^#\s+" + re.escape(version) + r"(?=$|[\s—–-])")
any_head = re.compile(r"^#\s+\d+(?:\.\d+)*\b")

start = None
for i, line in enumerate(lines):
    if head.match(line):
        start = i
        break

if start is None:
    sys.stderr.write("说明文件中没有 %s 版本小节\n" % version)
    sys.exit(1)

# Release 正文的一级标题只写版本号后的说明；版本号只出现在 Release 标题（v1.4）。
title = lines[start].lstrip("# ").strip()
title = re.sub(r"^\d+(?:\.\d+)*\s*[—–-]\s*", "", title)
out = ["## " + title]
for line in lines[start + 1:]:
    if any_head.match(line):
        break
    if line.strip() == "---":
        continue
    # 版本标题降为一级后，内部小标题统一下移一级，保持层级递增
    m = re.match(r"^(#{2,6})\s", line)
    if m:
        line = "#" + line
    out.append(line)

while out and not out[-1].strip():
    out.pop()

sys.stdout.write("\n".join(out) + "\n")
PY
