#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
MOBILE="$ROOT/mobile"
FLUTTER_DIR="${TMPDIR:-/tmp}/flutter-sdk"

if [ ! -x "$FLUTTER_DIR/bin/flutter" ]; then
  git clone --depth 1 --branch stable https://github.com/flutter/flutter.git "$FLUTTER_DIR"
fi

export PATH="$FLUTTER_DIR/bin:$PATH"
cd "$MOBILE"
flutter config --enable-web
flutter --version
flutter pub get
flutter build web --release
test -f "$MOBILE/build/web/index.html"
echo "SUREPESA Flutter Web preview build completed."
