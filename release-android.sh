#!/usr/bin/env bash
# One-step release APK: check the machine, build, verify the APK, then print the
# publish command. Never publishes or pushes anything itself.
# Must run on the bash 3.2 that ships with macOS, on Linux, and in the Git Bash
# of Git for Windows (release-android.cmd starts it there).
set +x
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_SLUG="pipihhh/Moonfin-Core"
PACKAGE_NAME="org.moonfin.androidtv.pipihhh"
# SHA-256 of the certificate every published APK is signed with (public).
CERT_SHA256="ab4e057a924defd52d2525b4fb3d207c848b07b1919b01f16d0b2eacd01d1727"
BUILD_TOOLS_VERSION="36.0.0"
KEYSTORE="$REPO_ROOT/android/app/release.keystore"
KEY_PROPERTIES="$REPO_ROOT/android/keystore.properties"

CHECK_ONLY=0
case "${1:-}" in
  "") ;;
  --check) CHECK_ONLY=1 ;;
  *) echo "Usage: $0 [--check]" >&2; exit 2 ;;
esac

PROBLEMS=""
problem() { PROBLEMS="${PROBLEMS}  - $1"$'\n'; }
warn() { echo "Warning: $1" >&2; }

sha256_of() {
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum
  else
    shasum -a 256
  fi
}

# --- Windows (Git Bash) ----------------------------------------------------

WINDOWS=0
EXE=""
case "$(uname -s)" in
  MINGW* | MSYS* | CYGWIN*) WINDOWS=1 EXE=".exe" ;;
esac

# Environment variables hold C:\... paths on Windows, which globs can't use, and
# Windows programs want C:/... back.
to_unix() {
  if [ "$WINDOWS" = 1 ] && [ -n "$1" ]; then cygpath -u "$1"; else printf '%s\n' "$1"; fi
}
native() {
  if [ "$WINDOWS" = 1 ]; then cygpath -m "$1"; else printf '%s\n' "$1"; fi
}
# For variables that other Windows tools read.
export_path() {
  if [ "$WINDOWS" = 1 ]; then export "$1=$(cygpath -w "$2")"; else export "$1=$2"; fi
}

PROGRAM_FILES="$(to_unix "${PROGRAMFILES:-${ProgramFiles:-}}")"
LOCAL_APP_DATA="$(to_unix "${LOCALAPPDATA:-}")"

# --- Flutter ---------------------------------------------------------------

find_flutter() {
  local candidate
  for candidate in "$(to_unix "${FLUTTER_BIN:-}")" "$(command -v flutter || true)" \
    "$HOME/flutter/bin/flutter" "$HOME/development/flutter/bin/flutter" \
    "$HOME/Documents/flutter/bin/flutter" \
    "$HOME/snap/flutter/common/flutter/bin/flutter" \
    /c/flutter/bin/flutter /c/src/flutter/bin/flutter; do
    if [ -n "$candidate" ] && [ -x "$candidate" ]; then
      printf '%s\n' "$candidate"
      return 0
    fi
  done
  return 1
}

if FLUTTER_BIN="$(find_flutter)"; then
  export FLUTTER_BIN
else
  problem "Flutter not found. Install Flutter 3.50.4, then add it to PATH or set FLUTTER_BIN=/path/to/flutter/bin/flutter."
fi

# --- JDK 17 ----------------------------------------------------------------

is_jdk17() {
  [ -n "$1" ] && [ -x "$1/bin/java$EXE" ] && [ -x "$1/bin/keytool$EXE" ] || return 1
  case "$("$1/bin/java$EXE" -version 2>&1)" in
    *'version "17.'* | *'version "17"'*) return 0 ;;
    *) return 1 ;;
  esac
}

jdk_candidates() {
  to_unix "${JAVA_HOME:-}"
  if [ "$WINDOWS" = 1 ]; then
    printf '%s\n' "$PROGRAM_FILES/Eclipse Adoptium"/jdk-17* \
      "$PROGRAM_FILES/Java"/jdk-17* "$PROGRAM_FILES/Microsoft"/jdk-17* \
      "$PROGRAM_FILES/Zulu"/zulu*17* "$PROGRAM_FILES/Amazon Corretto"/jdk17* \
      "$LOCAL_APP_DATA/Programs/Eclipse Adoptium"/jdk-17* "$HOME/.jdks"/*17*
    return 0
  fi
  if [ -x /usr/libexec/java_home ]; then /usr/libexec/java_home -v 17 2>/dev/null || true; fi
  printf '%s\n' /Library/Java/JavaVirtualMachines/*17*/Contents/Home \
    /opt/homebrew/opt/openjdk@17/libexec/openjdk.jdk/Contents/Home \
    /usr/local/opt/openjdk@17/libexec/openjdk.jdk/Contents/Home \
    /usr/lib/jvm/*17*
}

find_jdk17() {
  local candidate
  while IFS= read -r candidate; do
    if is_jdk17 "$candidate"; then
      printf '%s\n' "$candidate"
      return 0
    fi
  done < <(jdk_candidates)
  return 1
}

JDK17="$(find_jdk17 || true)"
if [ -n "$JDK17" ]; then
  export_path JAVA_HOME "$JDK17"
  # Flutter prefers Android Studio's bundled JDK over JAVA_HOME, so tell Gradle
  # directly as well. Both only affect this script's child processes.
  GRADLE_JAVA_HOME="$(native "$JDK17")"
  export GRADLE_OPTS="${GRADLE_OPTS:-} \"-Dorg.gradle.java.home=$GRADLE_JAVA_HOME\""
else
  problem "JDK 17 not found. Install one (for example Temurin 17) and set JAVA_HOME to it."
fi

# --- Android SDK -----------------------------------------------------------

find_sdk() {
  local candidate
  for candidate in "$(to_unix "${ANDROID_HOME:-}")" \
    "$(to_unix "${ANDROID_SDK_ROOT:-}")" "${LOCAL_APP_DATA:+$LOCAL_APP_DATA/Android/Sdk}" \
    "$HOME/Library/Android/sdk" "$HOME/Android/Sdk"; do
    if [ -n "$candidate" ] && [ -d "$candidate" ]; then
      printf '%s\n' "$candidate"
      return 0
    fi
  done
  return 1
}

# apksigner is run from its jar: its Windows launcher is a .bat file, which
# breaks on paths with spaces when started from Git Bash.
APKSIGNER_JAR=""
AAPT2=""
if SDK="$(find_sdk)"; then
  export_path ANDROID_HOME "$SDK"
  APKSIGNER_JAR="$SDK/build-tools/$BUILD_TOOLS_VERSION/lib/apksigner.jar"
  AAPT2="$SDK/build-tools/$BUILD_TOOLS_VERSION/aapt2$EXE"
  if [ ! -f "$APKSIGNER_JAR" ] || [ ! -x "$AAPT2" ]; then
    problem "Android build-tools $BUILD_TOOLS_VERSION missing in $SDK. Run: sdkmanager \"build-tools;$BUILD_TOOLS_VERSION\""
  fi
else
  problem "Android SDK not found. Install it (Android Studio or command line tools) and set ANDROID_HOME."
fi

# --- Symlinks --------------------------------------------------------------

# 'flutter pub get' links the plugins into windows/, which Windows only allows
# with Developer Mode on.
check_symlinks() {
  local dir
  dir="$(mktemp -d "$REPO_ROOT/.symlink-check.XXXXXX")"
  mkdir "$dir/target"
  if ! MSYS=winsymlinks:nativestrict ln -s "$dir/target" "$dir/link" 2>/dev/null; then
    problem "Windows does not allow symlinks here, Flutter plugins need them. Turn on Developer Mode (Settings, search 'developer') and keep the repository on an NTFS drive."
  fi
  rm -rf "$dir"
}

if [ "$WINDOWS" = 1 ]; then
  check_symlinks
fi

# --- Signing ---------------------------------------------------------------

# Value of key $1 in keystore.properties (plain key=value lines).
property() {
  sed -n "s/^[[:space:]]*$1[[:space:]]*=[[:space:]]*//p" "$KEY_PROPERTIES" | tr -d '\r' | tail -n 1
}

check_signing() {
  local missing=0
  if [ ! -f "$KEYSTORE" ]; then
    problem "Missing android/app/release.keystore. Copy the release keystore there (without it Gradle silently signs with the debug key)."
    missing=1
  fi
  if [ ! -f "$KEY_PROPERTIES" ]; then
    problem "Missing android/keystore.properties. Create it with storeType, storePassword, keyAlias and keyPassword (see README, Building)."
    return 0
  fi

  # Gradle reads the file byte by byte: a byte order mark becomes part of the
  # first name, and a lost keyAlias means a silent debug signature.
  case "$(head -c 3 "$KEY_PROPERTIES" | od -An -tx1 | tr -d ' \n')" in
    efbbbf* | fffe* | feff*)
      problem "android/keystore.properties starts with a byte order mark, which Gradle cannot read. Save it as UTF-8 without BOM."
      return 0
      ;;
  esac

  local key
  for key in storePassword keyAlias keyPassword; do
    if [ -z "$(property "$key")" ]; then
      problem "android/keystore.properties has no value for $key."
      missing=1
    fi
  done
  if [ "$missing" = 1 ] || [ -z "$JDK17" ]; then
    return 0
  fi

  local type alias fingerprint cert
  type="$(property storeType)"
  alias="$(property keyAlias)"
  cert="$(mktemp)"
  # -storepass:env keeps the password out of the process list and the output.
  # MSYS2_ENV_CONV_EXCL: Git Bash must not rewrite a password that looks like a path.
  if ! MSYS2_ENV_CONV_EXCL=MOONFIN_STOREPASS MOONFIN_STOREPASS="$(property storePassword)" \
    "$JDK17/bin/keytool$EXE" -exportcert -keystore "$(native "$KEYSTORE")" \
    ${type:+-storetype "$type"} -alias "$alias" -storepass:env MOONFIN_STOREPASS \
    -file "$(native "$cert")" >/dev/null 2>&1; then
    problem "Cannot read the certificate from release.keystore. Check storePassword, keyAlias and storeType in android/keystore.properties."
  else
    fingerprint="$(sha256_of <"$cert" | cut -d' ' -f1)"
    if [ "$fingerprint" != "$CERT_SHA256" ]; then
      problem "Wrong signing key: certificate SHA-256 is $fingerprint, published releases use $CERT_SHA256. An APK signed with it cannot update installed copies."
    fi
  fi
  rm -f "$cert"
}

check_signing

# --- Source tree -----------------------------------------------------------

# Localizations are regenerated by every build. Filtered here rather than with
# an exclude pathspec, which Git Bash may mistake for a path list and rewrite.
if DIRTY="$(git -C "$REPO_ROOT" status --porcelain)"; then
  DIRTY="$(printf '%s\n' "$DIRTY" | grep -v '^.. lib/l10n/app_localizations[^/]*\.dart$' || true)"
else
  DIRTY="(git status failed)"
fi
if [ -n "$DIRTY" ]; then
  problem "Uncommitted changes, commit them first so the release matches a commit:"$'\n'"$(printf '%s\n' "$DIRTY" | sed 's/^/      /')"
fi

# --- Version ---------------------------------------------------------------

version_line() { sed -n 's/^version:[[:space:]]*//p' | tr -d '[:space:]' | head -n 1; }

# Same ordering as AppUpdateService.isNewerVersion: is $1 newer than $2?
is_newer_version() {
  local a="${1#[vV]}" b="${2#[vV]}"
  a="${a%%+*}"
  b="${b%%+*}"
  local core_a="${a%%-*}" core_b="${b%%-*}" suffix_a="" suffix_b=""
  case "$a" in *-*) suffix_a="${a#*-}" ;; esac
  case "$b" in *-*) suffix_b="${b#*-}" ;; esac

  local i x y
  for i in 1 2 3 4; do
    x="$(printf '%s.' "$core_a" | cut -d. -f"$i" | tr -cd '0-9')"
    y="$(printf '%s.' "$core_b" | cut -d. -f"$i" | tr -cd '0-9')"
    if ((10#${x:-0} > 10#${y:-0})); then return 0; fi
    if ((10#${x:-0} < 10#${y:-0})); then return 1; fi
  done

  if [ -z "$suffix_a" ] || [ -z "$suffix_b" ]; then return 1; fi
  while [ -n "$suffix_a" ] && [ -n "$suffix_b" ]; do
    x="${suffix_a%%.*}"
    y="${suffix_b%%.*}"
    case "$suffix_a" in *.*) suffix_a="${suffix_a#*.}" ;; *) suffix_a="" ;; esac
    case "$suffix_b" in *.*) suffix_b="${suffix_b#*.}" ;; *) suffix_b="" ;; esac
    [ "$x" = "$y" ] && continue
    case "$x$y" in *[!0-9]*) return 1 ;; esac
    ((10#$x > 10#$y))
    return
  done
  # 3.1.2-pipihhh.1 > 3.1.2-pipihhh
  x="${suffix_a%%.*}"
  case "$x" in "" | *[!0-9]*) return 1 ;; esac
  ((10#$x > 0))
}

VERSION_LINE="$(version_line <"$REPO_ROOT/pubspec.yaml")"
VERSION="${VERSION_LINE%%+*}"
BUILD_NUMBER=""
case "$VERSION_LINE" in *+*) BUILD_NUMBER="${VERSION_LINE#*+}" ;; esac
echo "Version to release: $VERSION (build $BUILD_NUMBER)"

check_latest_release() {
  local response status tag latest_build
  response="$(curl -sL --max-time 20 -w $'\n%{http_code}' \
    "https://api.github.com/repos/$REPO_SLUG/releases/latest" 2>/dev/null | tr -d '\r')" || response=""
  status="${response##*$'\n'}"
  if [ "$status" = 404 ]; then
    return 0 # nothing published yet
  fi
  tag="$(printf '%s\n' "$response" | grep -o '"tag_name":[[:space:]]*"[^"]*"' | head -n 1 | cut -d'"' -f4 || true)"
  if [ "$status" != 200 ] || [ -z "$tag" ]; then
    warn "could not look up the latest release, version not compared."
    return 0
  fi

  if ! is_newer_version "$VERSION" "$tag"; then
    problem "Version $VERSION is not newer than the latest release $tag, installed apps would not offer the update. Raise 'version:' in pubspec.yaml (see README, Building)."
  fi

  latest_build="$(curl -sfL --max-time 20 \
    "https://raw.githubusercontent.com/$REPO_SLUG/$tag/pubspec.yaml" 2>/dev/null |
    version_line || true)"
  latest_build="${latest_build#*+}"
  case "$latest_build" in
    "" | *[!0-9]*) warn "could not read the build number of release $tag, build number not compared." ;;
    *)
      if ((10#$BUILD_NUMBER <= 10#$latest_build)); then
        problem "Build number $BUILD_NUMBER is not greater than $latest_build (release $tag), Android would refuse the upgrade. Raise the number after '+' in pubspec.yaml."
      fi
      ;;
  esac
}

check_tag() {
  local status=0
  if git -C "$REPO_ROOT" rev-parse -q --verify "refs/tags/$VERSION" >/dev/null; then
    problem "Tag $VERSION already exists locally. Pick a new version."
    return 0
  fi
  GIT_TERMINAL_PROMPT=0 git -C "$REPO_ROOT" ls-remote --exit-code --tags \
    "https://github.com/$REPO_SLUG.git" "refs/tags/$VERSION" >/dev/null 2>&1 || status=$?
  case "$status" in
    0) problem "Tag $VERSION already exists on $REPO_SLUG. Pick a new version." ;;
    2) ;; # not found
    *) warn "could not reach $REPO_SLUG, remote tags not checked." ;;
  esac
}

case "$BUILD_NUMBER" in
  "" | *[!0-9]*) problem "pubspec.yaml needs a version like x.y.z+number, got '$VERSION_LINE'." ;;
  *)
    check_latest_release
    check_tag
    ;;
esac

if [ -n "$PROBLEMS" ]; then
  printf '\nCannot release:\n%s' "$PROBLEMS" >&2
  exit 1
fi
echo "All checks passed."
if [ "$CHECK_ONLY" = 1 ]; then
  exit 0
fi

# --- Build -----------------------------------------------------------------

APK_NAME="Moonfin_Android_v${VERSION}.apk"
APK="$REPO_ROOT/$APK_NAME"
BUILD_OUTPUT="$REPO_ROOT/build/app/outputs/flutter-apk/app-mobile-release.apk"

# Nothing may be left behind that could be published by mistake: neither an
# older file nor one that did not pass verification.
remove_artifacts() { rm -f "$APK" "$APK.sha256" "$BUILD_OUTPUT"; }
VERIFIED=0
trap '[ "$VERIFIED" = 1 ] || remove_artifacts' EXIT
remove_artifacts

SKIP_AAB=1 bash "$REPO_ROOT/build-android.sh"

# --- Verify ----------------------------------------------------------------

fail() {
  echo "Error: $1 The APK was deleted." >&2
  exit 1
}

[ -f "$APK" ] || fail "the build produced no $APK_NAME."

# Windows programs end their lines with CRLF.
CERTS="$("$JDK17/bin/java$EXE" -jar "$(native "$APKSIGNER_JAR")" verify --print-certs "$(native "$APK")" | tr -d '\r')" ||
  fail "apksigner rejected the APK."
SIGNERS="$(printf '%s\n' "$CERTS" | sed -n 's/^.*certificate SHA-256 digest: *//p' | sort -u)"
[ "$SIGNERS" = "$CERT_SHA256" ] ||
  fail "the APK is signed with '${SIGNERS:-no certificate}', expected $CERT_SHA256."

BADGING="$("$AAPT2" dump badging "$(native "$APK")" | tr -d '\r')" || fail "aapt2 could not read the APK."
EXPECTED="package: name='$PACKAGE_NAME' versionCode='$BUILD_NUMBER' versionName='$VERSION'"
ACTUAL="$(printf '%s\n' "$BADGING" | grep '^package:' || true)"
case "$ACTUAL " in
  "$EXPECTED "*) ;;
  *) fail "unexpected APK identity. Expected \"$EXPECTED\", got \"$ACTUAL\"." ;;
esac

# "hash  filename" without a trailing newline, like the published releases.
printf '%s  %s' "$(sha256_of <"$APK" | cut -d' ' -f1)" "$APK_NAME" >"$APK.sha256"
VERIFIED=1

cat <<DONE

Verified: $APK
Checksum: $APK.sha256

To publish, push the commit and create the release:

  cd "$(native "$REPO_ROOT")"
  git push https://github.com/$REPO_SLUG.git HEAD:refs/heads/$(git -C "$REPO_ROOT" rev-parse --abbrev-ref HEAD)
  gh release create $VERSION $APK_NAME $APK_NAME.sha256 -R $REPO_SLUG --target $(git -C "$REPO_ROOT" rev-parse HEAD) --title $VERSION --latest --generate-notes
DONE
