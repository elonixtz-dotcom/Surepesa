#!/usr/bin/env bash
set -euo pipefail
# Explicit build automation avoids cloud metadata detection and SDK analytics.
export BOT=true CI=true FLUTTER_SUPPRESS_ANALYTICS=true DASH__SUPPRESS_ANALYTICS=true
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
flutter build web --release --no-web-resources-cdn
test -f build/web/index.html
