#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
sdk=${ANDROID_HOME:-${ANDROID_SDK_ROOT:-$HOME/Library/Android/sdk}}
tools="$sdk/build-tools/35.0.0"
if [[ -z ${JAVA_HOME:-} && -x /usr/libexec/java_home ]]; then JAVA_HOME=$(/usr/libexec/java_home -v 17); fi
export JAVA_HOME PATH="${JAVA_HOME:+$JAVA_HOME/bin:}$PATH"
out="$PWD/out"; mkdir -p "$out"
export ANDROID_HOME="$sdk"
variant=release; task=:assembleRelease; artifact=CineInsight.apk
if [[ ${1:-} == --fixture ]]; then variant=handsetFixture; task=:assembleHandsetFixture; artifact=CineInsight-fixture.apk; fi
"${GRADLE_BIN:-./gradlew}" "$task" -x "lintVital${task#:assemble}" --console=plain
state=${CINEINSIGHT_ANDROID_STATE:-$HOME/.cineinsight-android}; mkdir -p "$state"; chmod 700 "$state"
umask 077
if [[ ! -f "$state/signing.p12" ]]; then
  keytool -genkeypair -alias viewer -keystore "$state/signing.p12" -storepass changeit -keypass changeit -keyalg RSA -keysize 3072 -validity 10000 -dname 'CN=CineInsight local Android build'
fi
"$tools/apksigner" sign --ks "$state/signing.p12" --ks-pass pass:changeit --out "$out/$artifact" build/outputs/apk/"$variant"/*-unsigned.apk
"$tools/apksigner" verify "$out/$artifact"
echo "$out/$artifact"
