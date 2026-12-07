#!/usr/bin/env bash
set -euo pipefail
FLUTTER_DIR="${TMPDIR:-/tmp}/flutter-sdk"
if [ ! -x "$FLUTTER_DIR/bin/flutter" ]; then
  git clone --depth 1 --branch stable https://github.com/flutter/flutter.git "$FLUTTER_DIR"
fi
export PATH="$FLUTTER_DIR/bin:$PATH"
cd "$(dirname "$0")"
flutter config --enable-web
flutter --version
bash fetch-brand-assets.sh
flutter pub get
if [ "${VERCEL:-0}" = "1" ]; then
  flutter test
fi
flutter build web --release
test -f build/web/index.html
