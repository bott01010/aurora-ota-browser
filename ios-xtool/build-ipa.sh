#!/usr/bin/env bash
# 在 WSL(Ubuntu) 中用 xtool 交叉编译 AuroraOTA 并打包未签名 IPA。
# 用法（在 WSL 里、仓库根目录下执行）：bash ios-xtool/build-ipa.sh
# 产物：dist/AuroraOTA-unsigned.ipa（同时保留在 WSL ~/aurora-ota/xtool/AuroraOTA.ipa）
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$HERE/.." && pwd)"
WORK="${AURORA_WORK:-$HOME/aurora-ota}"

export PATH="/opt/swift-6.4.3-RELEASE-ubuntu24.04/usr/bin:$PATH"
unset http_proxy https_proxy HTTP_PROXY HTTPS_PROXY all_proxy ALL_PROXY

echo "== 同步工程: $HERE -> $WORK =="
mkdir -p "$WORK"
rsync -a --delete --exclude .build --exclude xtool --exclude .bsp "$HERE/." "$WORK/"

cd "$WORK"
echo "== xtool dev build -c release --ipa =="
xtool dev build -c release --ipa

IPA="$WORK/xtool/AuroraOTA.ipa"
[ -f "$IPA" ] || { echo "未找到 IPA: $IPA" >&2; exit 1; }

mkdir -p "$ROOT/dist"
cp "$IPA" "$ROOT/dist/AuroraOTA-unsigned.ipa"
echo "== 产物: $ROOT/dist/AuroraOTA-unsigned.ipa =="
ls -la "$ROOT/dist/AuroraOTA-unsigned.ipa"
sha256sum "$ROOT/dist/AuroraOTA-unsigned.ipa"
