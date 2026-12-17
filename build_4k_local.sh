#!/usr/bin/env bash
# 在 macOS + Xcode 上编译带 4K 解锁的 PiliPlus IPA
# 用法： cd piliplus_src && bash build_4k_local.sh
set -euo pipefail

echo "==> [1/5] 清理与依赖"
flutter clean
flutter pub get

echo "==> [2/5] 生成版本信息（原项目脚本）"
pwsh -File lib/scripts/build.ps1 || \
  powershell -File lib/scripts/build.ps1 || true

echo "==> [3/5] 应用原项目 iOS 补丁"
pwsh -File lib/scripts/patch.ps1 iOS || \
  powershell -File lib/scripts/patch.ps1 iOS || true

echo "==> [4/5] 校验 4K patch 已就位"
grep -q "playView" lib/grpc/url.dart
test -f lib/grpc/playurl.dart
grep -q "GrpcPlayUrl.playView" lib/pages/video/controller.dart
grep -q "enabled: true" lib/pages/video/widgets/header_control.dart
echo "4K patch verified."

echo "==> [5/5] 编译 IPA（不签名，产出后可自行重签/注入）"
flutter build ios --release --no-codesign \
  --dart-define-from-file=pili_release.json

echo "==> 完成。IPA 在 build/ios/ipa/ 下（若无 ipa 目录，产物在 build/ios/iphoneos/Runner.app）"
ls -la build/ios/ipa/ 2>/dev/null || ls -la build/ios/iphoneos/ 2>/dev/null || true
