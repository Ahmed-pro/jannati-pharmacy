#!/usr/bin/env bash
# يبني النسخة التجريبية للأندرويد بحجم صغير: في مجلد مؤقت، بلا مكتبات Firebase
# ولا ملف ويندوز، وبمكتبات مضغوطة. الكود الأصلي لا يتغير.
#   tool/build_trial.sh <مجلد العمل> <رقم التواصل>
set -euo pipefail
src=$(cd "$(dirname "$0")/.." && pwd)
work=$1 contact=$2
mkdir -p "$work"
[ -z "$(ls -A "$work")" ] || { echo "المجلد غير فارغ: $work" >&2; exit 1; }
cp -r "$src"/{lib,assets,android,pubspec.yaml,pubspec.lock,analysis_options.yaml} "$work/"
cd "$work"
rm -f android/app/google-services.json
cp "$src/tool/trial/firebase_setup.dart.txt" lib/cloud/firebase_setup.dart
rm lib/cloud/firebase_cloud_backend.dart lib/cloud/firebase_config.dart \
  lib/sync/firestore_remote_store.dart lib/license/firestore_revocation.dart
sed -i -E '/^  (firebase_core|firebase_auth|cloud_firestore):/d' pubspec.yaml
# win_ble تأتي مع مكتبة الطابعة ومعها برنامج ويندوز لا يلزم الجوال.
win=$(ls -d "${PUB_CACHE:-$HOME/.pub-cache}"/hosted/pub.dev/win_ble-* | tail -1)
cp -r "$win" win_ble
sed -i '/^  assets:/,/BLEServer.exe/d' win_ble/pubspec.yaml
printf '\ndependency_overrides:\n  win_ble:\n    path: win_ble\n' >> pubspec.yaml
flutter pub get
flutter build apk --release --split-per-abi --target-platform android-arm64,android-arm \
  --obfuscate --split-debug-info=symbols \
  --dart-define=DEMO=true --dart-define="DEMO_CONTACT=$contact"
ls -l build/app/outputs/flutter-apk/*.apk
