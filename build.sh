#!/usr/bin/env bash
#
# 鏃?Gradle 鏋勫缓鑴氭湰銆傚彧闇€瑕?JDK 17 + Android SDK锛坆uild-tools + platform锛夈€?#
# 鐢ㄦ硶锛?#   ./build.sh                # 鍑?debug + release 涓や釜鍖?#   ./build.sh debug          # 鍙嚭 debug
#   ./build.sh release        # 鍙嚭 release
#
# 鐜鍙橀噺锛?#   ANDROID_HOME   SDK 璺緞锛岄粯璁?/opt/android
#   KEYSTORE       瀵嗛挜璺緞锛岄粯璁?../release.keystore.p12
#   KS_ALIAS       瀵嗛挜鍒悕锛岄粯璁?shuo
#   KS_PASS        搴撳瘑鐮侊紝榛樿 shuo
#   KEY_PASS       瀵嗛挜瀵嗙爜锛岄粯璁?shuo
#
# release 鎵句笉鍒板瘑閽ユ椂锛岄€€鍥?debug 绛惧悕锛屼笉浼氫腑鏂€?set -euo pipefail
cd "$(dirname "$0")"

# ---------------- 閰嶇疆 ----------------
PROJECT="adskill"
VERSION="4.3"
VERSION_CODE="7"

ANDROID_HOME="${ANDROID_HOME:-/opt/android}"
BT_VERSION="${BT_VERSION:-35.0.0}"
PLATFORM="${PLATFORM:-android-35}"
MIN_SDK="${MIN_SDK:-26}"
TARGET_SDK="${TARGET_SDK:-35}"

KEYSTORE="${KEYSTORE:-../release.keystore.p12}"
KS_ALIAS="${KS_ALIAS:-shuo}"
KS_PASS="${KS_PASS:-shuo}"
KEY_PASS="${KEY_PASS:-shuo}"

MODE="${1:-both}"

BT="$ANDROID_HOME/build-tools/$BT_VERSION"
AJ="$ANDROID_HOME/platforms/$PLATFORM/android.jar"
OUT="dist"
WORK=".build"

# ---------------- 妫€鏌?----------------
die() { echo "閿欒: $*" >&2; exit 1; }

[ -d "$BT" ] || die "鎵句笉鍒?build-tools: $BT
  瑁咃細sdkmanager 'build-tools;$BT_VERSION'"
[ -f "$AJ" ] || die "鎵句笉鍒?platform: $AJ
  瑁咃細sdkmanager 'platforms;$PLATFORM'"

if [ -n "${JAVA_HOME:-}" ] && [ -x "$JAVA_HOME/bin/javac" ]; then
    JAVAC="$JAVA_HOME/bin/javac"
    JAVA="$JAVA_HOME/bin/java"
    KEYTOOL="$JAVA_HOME/bin/keytool"
else
    JAVAC="$(command -v javac || true)"
    JAVA="$(command -v java || true)"
    KEYTOOL="$(command -v keytool || true)"
    [ -n "$JAVAC" ] || die "鎵句笉鍒?javac锛岃 JDK 17"
fi

# arm64 璺?x86_64 build-tools 闇€瑕?qemu
RUN=""
if ! "$BT/aapt2" version >/dev/null 2>&1; then
    if command -v qemu-x86_64-static >/dev/null 2>&1; then
        RUN="qemu-x86_64-static"
        echo ">> build-tools 闇€瑕?qemu 杞瘧"
    fi
fi

# libxposed api
API_JAR=""
for c in "app/libs/api-102.0.0.aar" "lib/api-102.0.0.aar"; do
    [ -f "$c" ] && API_JAR="$c" && break
done
[ -n "$API_JAR" ] || die "鎵句笉鍒?libxposed api锛屾妸 api-102.0.0.aar 鏀惧埌 app/libs/"

# ---------------- 缂栬瘧 ----------------
echo ">> 娓呯悊"
rm -rf "$WORK"
mkdir -p "$WORK"/{gen,cls,dex,res} "$OUT"

if [[ "$API_JAR" == *.aar ]]; then
    unzip -o -q "$API_JAR" classes.jar -d "$WORK/aar"
    cp "$WORK/aar/classes.jar" "$WORK/api.jar"
else
    cp "$API_JAR" "$WORK/api.jar"
fi

echo ">> AndroidManifest"
sed 's|xmlns:android="http://schemas.android.com/apk/res/android"|xmlns:android="http://schemas.android.com/apk/res/android" package="io.github.shuoh118.adskill"|' \
    app/src/main/AndroidManifest.xml > "$WORK/AndroidManifest.xml"

echo ">> aapt2 compile"
$RUN "$BT/aapt2" compile --dir app/src/main/res -o "$WORK/res.zip"

echo ">> aapt2 link"
$RUN "$BT/aapt2" link \
    -o "$WORK/base.apk" \
    --manifest "$WORK/AndroidManifest.xml" \
    -I "$AJ" \
    -R "$WORK/res.zip" \
    --java "$WORK/gen" \
    --min-sdk-version "$MIN_SDK" \
    --target-sdk-version "$TARGET_SDK" \
    --version-code "$VERSION_CODE" \
    --version-name "$VERSION"

echo ">> javac"
find app/src/main/java "$WORK/gen" -name "*.java" > "$WORK/srcs.txt"
"$JAVAC" -source 17 -target 17 -encoding UTF-8 \
    -classpath "$AJ:$WORK/api.jar" \
    -d "$WORK/cls" \
    @"$WORK/srcs.txt"

echo ">> d8"
"$JAVA" -cp "$BT/lib/d8.jar" com.android.tools.r8.D8 \
    --min-api "$MIN_SDK" \
    --output "$WORK/dex" \
    $(find "$WORK/cls" -name "*.class")

echo ">> 鎵撳寘"
cp "$WORK/dex/classes.dex" "$WORK/"
cp -r app/src/main/resources/META-INF "$WORK/res/"
(
    cd "$WORK"
    zip -q -j base.apk classes.dex
    cd res
    zip -q -r "../base.apk" META-INF
)

echo ">> zipalign"
$RUN "$BT/zipalign" -f -p 4 "$WORK/base.apk" "$WORK/aligned.apk"

# ---------------- 绛惧悕 ----------------
# debug 瀵嗛挜锛欰ndroid 瀹樻柟閫氱敤 debug keystore锛屼笌 Android Studio 涓€鑷?DEBUG_KS="$HOME/.android/debug.keystore"
DEBUG_ALIAS="androiddebugkey"
DEBUG_PASS="android"

ensure_debug_ks() {
    if [ -f "$DEBUG_KS" ]; then
        return 0
    fi
    [ -n "$KEYTOOL" ] || return 1
    mkdir -p "$(dirname "$DEBUG_KS")"
    "$KEYTOOL" -genkeypair -v \
        -keystore "$DEBUG_KS" \
        -storepass "$DEBUG_PASS" \
        -keypass "$DEBUG_PASS" \
        -alias "$DEBUG_ALIAS" \
        -keyalg RSA -keysize 2048 -validity 10000 \
        -dname "CN=Android Debug,O=Android,C=US" >/dev/null 2>&1
}

sign_with() {
    local ks="$1" alias="$2" pass="$3" out="$4" label="$5"
    "$JAVA" -jar "$BT/lib/apksigner.jar" sign \
        --ks "$ks" \
        --ks-type PKCS12 \
        --ks-key-alias "$alias" \
        --ks-pass "pass:$pass" \
        --key-pass "pass:$pass" \
        --min-sdk-version "$MIN_SDK" \
        --v1-signing-enabled false \
        --v2-signing-enabled true \
        --v3-signing-enabled true \
        --out "$out" \
        "$WORK/aligned.apk" || return 1
    echo "   绛惧悕: $label"
    return 0
}

build_debug() {
    echo ">> 鏋勫缓 debug 绛惧悕鐗?
    if ! ensure_debug_ks; then
        echo "   !! 鏃犳硶鐢熸垚 debug 瀵嗛挜锛岃烦杩?
        return 1
    fi
    local out="$OUT/$PROJECT-$VERSION-debug.apk"
    "$JAVA" -jar "$BT/lib/apksigner.jar" sign \
        --ks "$DEBUG_KS" \
        --ks-type JKS \
        --ks-key-alias "$DEBUG_ALIAS" \
        --ks-pass "pass:$DEBUG_PASS" \
        --key-pass "pass:$DEBUG_PASS" \
        --min-sdk-version "$MIN_SDK" \
        --v1-signing-enabled false \
        --v2-signing-enabled true \
        --v3-signing-enabled true \
        --out "$out" \
        "$WORK/aligned.apk" || return 1
    echo "   -> $out"
}

build_release() {
    echo ">> 鏋勫缓 release 绛惧悕鐗?
    local out="$OUT/$PROJECT-$VERSION-release.apk"
    if [ -f "$KEYSTORE" ]; then
        sign_with "$KEYSTORE" "$KS_ALIAS" "$KS_PASS" "$out" "release (浣犵殑瀵嗛挜)" || return 1
        echo "   楠岃瘉:"
        "$JAVA" -jar "$BT/lib/apksigner.jar" verify -v --min-sdk-version "$MIN_SDK" "$out" 2>&1 | sed 's/^/     /'
    else
        echo "   !! 鎵句笉鍒?$KEYSTORE锛屾敼鐢?debug 绛惧悕"
        if ! ensure_debug_ks; then
            echo "   !! 涔熸棤娉曠敓鎴?debug 瀵嗛挜锛岃烦杩?
            return 1
        fi
        "$JAVA" -jar "$BT/lib/apksigner.jar" sign \
            --ks "$DEBUG_KS" \
            --ks-type JKS \
            --ks-key-alias "$DEBUG_ALIAS" \
            --ks-pass "pass:$DEBUG_PASS" \
            --key-pass "pass:$DEBUG_PASS" \
            --min-sdk-version "$MIN_SDK" \
            --out "$out" \
            "$WORK/aligned.apk" || return 1
    fi
    echo "   -> $out"
}

case "$MODE" in
    debug)   build_debug ;;
    release) build_release ;;
    both)    build_debug; build_release ;;
    *)       die "鏈煡妯″紡: $MODE锛堝彲閫?debug / release / both锛? ;;
esac

echo
echo "================================================"
echo "鏋勫缓瀹屾垚"
ls -lh "$OUT"/*.apk 2>/dev/null || true
echo "================================================"

