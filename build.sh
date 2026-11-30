#!/usr/bin/env bash
# STREAM Remote branding layer for jqssun/android-bt-remote (GPL-3.0)
# This script intentionally preserves the upstream HID implementation and patches.

VERSION_CODE="8"
VERSION_NAME="2.0.0"
APPLICATION_ID="com.streamremote.tvremote"
APP_LABEL="STREAM Remote"
REPOSITORY_URL="https://github.com/hsino-crypto/STREAM-Remote"

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SRC_DIR="$ROOT_DIR/src"
APP_DIR="$SRC_DIR/app"
APP_GRADLE="$APP_DIR/build.gradle.kts"
STRINGS_DIR="$APP_DIR/src/main/res"
CONSTANTS_FILE="$APP_DIR/src/main/java/com/atharok/btremote/common/utils/Constants.kt"

for required in "$SRC_DIR/.git" "$APP_GRADLE" "$CONSTANTS_FILE"; do
  if [[ ! -e "$required" ]]; then
    echo "ERROR: Required upstream file not found: $required" >&2
    echo "Make sure GitHub Actions checks out submodules recursively." >&2
    exit 2
  fi
done

# Preserve the upstream patch workflow. These are the same patch commits
# supplied by jqssun/android-bt-remote; do not rewrite HID source files.
rm -rf "$ROOT_DIR/.git/modules/src/rebase-apply"
(
  cd "$SRC_DIR"
  git am --whitespace=nowarn --keep-non-patch "$ROOT_DIR"/patches/*.patch
)

# Overlay the fork's launcher/splash/notification resources.
mkdir -p "$STRINGS_DIR"
if [[ -d "$ROOT_DIR/res" ]]; then
  cp -R "$ROOT_DIR/res/." "$STRINGS_DIR/"
fi

# Rebrand package identity and version in the upstream Android module.
python3 - "$APP_GRADLE" "$APPLICATION_ID" "$VERSION_CODE" "$VERSION_NAME" <<'PY'
import pathlib, re, sys
p = pathlib.Path(sys.argv[1])
app_id, version_code, version_name = sys.argv[2:]
s = p.read_text(encoding='utf-8')
s, n_id = re.subn(r'applicationId\s*=\s*"[^"]+"', f'applicationId = "{app_id}"', s, count=1)
s, n_code = re.subn(r'versionCode\s*=\s*\d+', f'versionCode = {version_code}', s, count=1)
s, n_name = re.subn(r'versionName\s*=\s*"[^"]+"', f'versionName = "{version_name}"', s, count=1)
if not (n_id and n_code and n_name):
    raise SystemExit(f'Could not safely rebrand Gradle file: applicationId={n_id}, versionCode={n_code}, versionName={n_name}')
p.write_text(s, encoding='utf-8')
PY

# Replace the launcher label in every existing locale without replacing whole
# strings.xml files (which could remove resources from the upstream app).
python3 - "$STRINGS_DIR" "$APP_LABEL" <<'PY'
import pathlib, re, sys
root = pathlib.Path(sys.argv[1])
label = sys.argv[2]
files = list(root.glob('values*/strings.xml'))
if not files:
    raise SystemExit('No values*/strings.xml files found; refusing to continue.')
for p in files:
    s = p.read_text(encoding='utf-8')
    s2, n = re.subn(r'(<string\s+name="app_name"[^>]*>).*?(</string>)', lambda m: m.group(1) + label + m.group(2), s, count=1, flags=re.S)
    if n:
        p.write_text(s2, encoding='utf-8')
PY

# Localize the launcher label for Arabic device locale, without replacing or
# duplicating an upstream app_name resource if one already exists.
AR_DIR="$STRINGS_DIR/values-ar"
mkdir -p "$AR_DIR"
python3 - "$AR_DIR" <<'PY'
import pathlib, re, sys
folder = pathlib.Path(sys.argv[1])
files = list(folder.glob('*.xml'))
found = False
for p in files:
    s = p.read_text(encoding='utf-8')
    if re.search(r'<string\s+name="app_name"', s):
        s = re.sub(r'(<string\s+name="app_name"[^>]*>).*?(</string>)', r'\1تحكم STREAM\2', s, count=1, flags=re.S)
        p.write_text(s, encoding='utf-8')
        found = True
        break
if not found:
    (folder / 'stream_remote_brand.xml').write_text('''<?xml version="1.0" encoding="utf-8"?>\n<resources>\n    <string name="app_name">تحكم STREAM</string>\n</resources>\n''', encoding='utf-8')
PY

# Point About/source links to the user's maintained fork.
python3 - "$CONSTANTS_FILE" "$REPOSITORY_URL" <<'PY'
import pathlib, re, sys
p = pathlib.Path(sys.argv[1])
url = sys.argv[2]
s = p.read_text(encoding='utf-8')
for key in ('SOURCE_CODE_LINK', 'WEB_SITE_LINK'):
    pattern = rf'(const val {key}\s*=\s*)"[^"]*"'
    s, n = re.subn(pattern, lambda m: m.group(1) + '"' + url + '"', s, count=1)
    if not n:
        print(f'WARNING: {key} not found; leaving upstream constant unchanged.', file=sys.stderr)
p.write_text(s, encoding='utf-8')
PY

echo "STREAM Remote 2.0 branding applied. Upstream HID source and patches were preserved."
