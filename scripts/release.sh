#!/bin/bash
# 从仓库当前版本生成 release 并上传产物。
#
# 用法：./scripts/release.sh <dmg路径> <release说明markdown路径>
#
# 做的事：
#   1. 读工程里的 MARKETING_VERSION 作为标签（v1.1 形式）
#   2. 用说明文件内容作为 release 正文（只放当前版本这一节）
#   3. 上传 DMG 作为 release 资产
#
# 说明文件建议由 ./scripts/release-notes.sh <版本> 从 RELEASE_NOTES.md 提取。
#
# 依赖：curl、python3、环境变量 GITHUB_TOKEN（需 repo 权限）。
# 不依赖 workflow scope，因此不改 .github/workflows/。

set -euo pipefail

DMG="${1:?用法: release.sh <dmg路径> <说明md路径>}"
NOTES="${2:?用法: release.sh <dmg路径> <说明md路径>}"
REPO="${REPO:-byteat/PDFSealStudio}"
TOKEN="${GITHUB_TOKEN:?需要 GITHUB_TOKEN}"

[ -f "$DMG" ] || { echo "找不到 DMG: $DMG" >&2; exit 1; }
[ -f "$NOTES" ] || { echo "找不到说明文件: $NOTES" >&2; exit 1; }

# 版本号取自工程配置，避免手写漂移
VERSION=$(grep -m1 'MARKETING_VERSION = ' PDFSealStudio.xcodeproj/project.pbxproj \
          | sed 's/.*= \(.*\);/\1/' | tr -d ' ')
TAG="v${VERSION}"
echo "版本: $TAG"

# 已存在则先删除该 release（便于重跑），标签一并清理
EXISTING=$(curl -s -H "Authorization: Bearer $TOKEN" \
  "https://api.github.com/repos/$REPO/releases/tags/$TAG" \
  | python3 -c "import json,sys; d=json.load(sys.stdin); print(d.get('id',''))")

if [ -n "$EXISTING" ]; then
  echo "已存在 release id=${EXISTING}，先删除"
  curl -s -X DELETE -H "Authorization: Bearer $TOKEN" \
    "https://api.github.com/repos/$REPO/releases/$EXISTING" > /dev/null
  curl -s -X DELETE -H "Authorization: Bearer $TOKEN" \
    "https://api.github.com/repos/$REPO/git/refs/tags/$TAG" > /dev/null || true
fi

# 创建 release
BODY=$(python3 -c "
import json,sys
print(json.dumps({
  'tag_name': sys.argv[1],
  'name': sys.argv[1],
  'body': open(sys.argv[2]).read(),
  'draft': False,
  'prerelease': False,
}))" "$TAG" "$NOTES")

RESP=$(curl -s -X POST -H "Authorization: Bearer $TOKEN" \
  -H "Content-Type: application/json" \
  "https://api.github.com/repos/$REPO/releases" -d "$BODY")
UPLOAD=$(echo "$RESP" | python3 -c "import json,sys; d=json.load(sys.stdin); print(d.get('upload_url','').split('{')[0])")
if [ -z "$UPLOAD" ]; then
  echo "创建 release 失败:"; echo "$RESP" | head -20; exit 1
fi

# 上传资产
NAME=$(basename "$DMG")
curl -s -X POST -H "Authorization: Bearer $TOKEN" \
  -H "Content-Type: application/octet-stream" \
  --data-binary "@$DMG" \
  "${UPLOAD}?name=${NAME}" -o /dev/null -w "上传 $NAME: %{http_code}\n"

echo "完成: https://github.com/$REPO/releases/tag/$TAG"
