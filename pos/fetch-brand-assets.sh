#!/usr/bin/env bash
set -eu
cd "$(dirname "$0")"
mkdir -p assets/brands
fetch_png() {
  local name="$1" url="$2" tmp
  tmp="$(mktemp)"
  if curl --fail --location --silent --show-error --proto '=https' --max-time 20 --max-filesize 2000000 "$url" -o "$tmp" &&
     [ "$(od -An -tx1 -N8 "$tmp" | tr -d ' \n')" = '89504e470d0a1a0a' ]; then
    mv "$tmp" "assets/brands/$name.png"
    echo "Bundled brand artwork: $name"
  else
    rm -f "$tmp"
    echo "Artwork unavailable: $name (name fallback)" >&2
  fi
}
fetch_png mpesa 'https://upload.wikimedia.org/wikipedia/commons/0/0b/M-PESA.png' &
fetch_png mixx 'https://images.seeklogo.com/logo-png/56/1/mixx-by-yas-logo-png_seeklogo-568880.png' &
fetch_png airtel 'https://images.seeklogo.com/logo-png/52/1/airtel-money-tanzania-logo-png_seeklogo-527192.png' &
fetch_png halopesa 'https://images.seeklogo.com/logo-png/52/1/halo-pesa-tanzania-logo-png_seeklogo-527226.png' &
fetch_png crdb 'https://images.seeklogo.com/logo-png/35/1/crdb-bank-tanzania-logo-png_seeklogo-356585.png' &
wait
