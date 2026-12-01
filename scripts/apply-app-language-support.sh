#!/usr/bin/env bash
set -euo pipefail
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SRC_DIR="$ROOT_DIR/src"
APP_DIR="$SRC_DIR/app"
GRADLE_FILE="$APP_DIR/build.gradle.kts"
MAIN_ACTIVITY="$APP_DIR/src/main/java/com/atharok/btremote/presentation/activities/MainActivity.kt"
SETTINGS_SCREEN="$APP_DIR/src/main/java/com/atharok/btremote/ui/screens/SettingsScreen.kt"
MANIFEST="$APP_DIR/src/main/AndroidManifest.xml"
RES_DIR="$APP_DIR/src/main/res"

for required in "$GRADLE_FILE" "$MAIN_ACTIVITY" "$SETTINGS_SCREEN" "$MANIFEST" "$RES_DIR"; do
  if [[ ! -e "$required" ]]; then
    echo "::error::Required source path not found: $required" >&2
    exit 2
  fi
done

python3 - "$GRADLE_FILE" "$MAIN_ACTIVITY" "$SETTINGS_SCREEN" "$MANIFEST" "$RES_DIR" <<'PY'
from pathlib import Path
import re
import sys

gradle_path, activity_path, settings_path, manifest_path, res_dir = map(Path, sys.argv[1:])

# 1. Add AppCompat dependency. The app's minSdk is 28, which is supported.
gradle = gradle_path.read_text(encoding="utf-8")
if 'androidx.appcompat:appcompat' not in gradle:
    gradle, count = re.subn(
        r'(dependencies\s*\{\s*)',
        r'\1    implementation("androidx.appcompat:appcompat:1.8.0")\n',
        gradle,
        count=1,
    )
    if count != 1:
        raise SystemExit("Could not safely add AppCompat dependency to app/build.gradle.kts")
    gradle_path.write_text(gradle, encoding="utf-8")

# 2. Use AppCompatActivity so AppCompatDelegate application locales work on API 32 and lower.
activity = activity_path.read_text(encoding="utf-8")
if "import androidx.activity.ComponentActivity" in activity:
    activity = activity.replace(
        "import androidx.activity.ComponentActivity",
        "import androidx.appcompat.app.AppCompatActivity",
        1,
    )
if "class MainActivity : ComponentActivity()" in activity:
    activity = activity.replace(
        "class MainActivity : ComponentActivity()",
        "class MainActivity : AppCompatActivity()",
        1,
    )
if "class MainActivity : AppCompatActivity()" not in activity:
    raise SystemExit("MainActivity was not converted to AppCompatActivity; refusing to continue.")
activity_path.write_text(activity, encoding="utf-8")

# 3. Replace the Android 13-only settings shortcut with an in-app picker.
settings = settings_path.read_text(encoding="utf-8")
for old_import in (
    "import android.content.Intent\n",
    "import android.net.Uri\n",
    "import android.os.Build\n",
    "import android.provider.Settings\n",
    "import androidx.activity.compose.LocalActivity\n",
):
    settings = settings.replace(old_import, "")
if "import androidx.appcompat.app.AppCompatDelegate" not in settings:
    settings = settings.replace(
        "import androidx.annotation.StringRes\n",
        "import androidx.annotation.StringRes\nimport androidx.appcompat.app.AppCompatDelegate\nimport androidx.core.os.LocaleListCompat\n",
        1,
    )

old_block = '''            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                val activity = LocalActivity.current
                SettingsText(
                    text = stringResource(id = R.string.language),
                    modifier = Modifier
                        .clickable {
                            activity?.startActivity(
                                Intent(
                                    Settings.ACTION_APP_LOCALE_SETTINGS,
                                    Uri.fromParts("package", activity.packageName, null)
                                )
                            )
                        }
                        .fillMaxWidth()
                        .padding(
                            horizontal = horizontalPadding,
                            vertical = verticalPadding
                        )
                )
            }
'''
new_block = '''            val currentLocaleTags = AppCompatDelegate.getApplicationLocales().toLanguageTags()
            val currentAppLanguage = when {
                currentLocaleTags.startsWith("ar", ignoreCase = true) -> "ar"
                currentLocaleTags.startsWith("en", ignoreCase = true) -> "en"
                else -> "system"
            }

            SettingsListDialog(
                title = R.string.app_language,
                dialogMessage = context.getString(R.string.app_language_info),
                value = currentAppLanguage,
                onValueChange = { languageTag ->
                    val locales = when (languageTag) {
                        "ar" -> LocaleListCompat.forLanguageTags("ar")
                        "en" -> LocaleListCompat.forLanguageTags("en")
                        else -> LocaleListCompat.getEmptyLocaleList()
                    }
                    AppCompatDelegate.setApplicationLocales(locales)
                },
                items = listOf("system", "ar", "en"),
                convertValueToString = { languageTag ->
                    when (languageTag) {
                        "ar" -> context.getString(R.string.language_arabic)
                        "en" -> context.getString(R.string.language_english)
                        else -> context.getString(R.string.language_system_default)
                    }
                },
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(
                        horizontal = horizontalPadding,
                        vertical = verticalPadding
                    )
            )
'''
if old_block in settings:
    settings = settings.replace(old_block, new_block, 1)
elif "AppCompatDelegate.getApplicationLocales()" not in settings:
    raise SystemExit("Could not find the original Android 13 language shortcut in SettingsScreen.kt")
settings_path.write_text(settings, encoding="utf-8")

# 4. Enable AppCompat's persistent locale storage for API 32 and lower.
manifest = manifest_path.read_text(encoding="utf-8")
service_name = "androidx.appcompat.app.AppLocalesMetadataHolderService"
if service_name not in manifest:
    service = '''    <service
        android:name="androidx.appcompat.app.AppLocalesMetadataHolderService"
        android:enabled="false"
        android:exported="false">
        <meta-data
            android:name="autoStoreLocales"
            android:value="true" />
    </service>
'''
    manifest, count = re.subn(r"</application\s*>", service + r"</application>", manifest, count=1)
    if count != 1:
        raise SystemExit("Could not insert AppCompat locale storage service into AndroidManifest.xml")
    manifest_path.write_text(manifest, encoding="utf-8")

# 5. Change every matching theme definition. Keep the existing light/no-action-bar base.
theme_files = list(res_dir.glob("values*/*.xml"))
theme_matches = 0
for path in theme_files:
    content = path.read_text(encoding="utf-8")
    updated, count = re.subn(
        r'(<style\s+name="Theme\.BTRemote"\s+parent=")[^"]+("\s*/?>)',
        r'\1Theme.AppCompat.Light.NoActionBar\2',
        content,
    )
    if count:
        path.write_text(updated, encoding="utf-8")
        theme_matches += count
if theme_matches == 0:
    raise SystemExit("Could not find style Theme.BTRemote in values*/ XML resources")

print("App language support applied successfully.")
print("- AppCompat dependency and MainActivity updated")
print("- In-app language picker added")
print("- Automatic locale persistence enabled")
print(f"- Updated {theme_matches} Theme.BTRemote style definition(s)")
PY
