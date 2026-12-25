#!/usr/bin/env bash
# © 2024-2026 Бутаев Алексей Юрьевич. All rights reserved. PROPRIETARY AND CONFIDENTIAL.
#
# Регенерирует нативные проекты платформ (android/ios/macos/windows/linux)
# и применяет патчи ЧАРО, необходимые для сборки:
#   • Android: core library desugaring (flutter_local_notifications),
#     applicationId, разрешение INTERNET в release-манифесте
#   • iOS: строки разрешений камеры/микрофона/фото/геолокации,
#     отключение кодоподписи (CI-сборки без Apple Developer Team)
#   • pub-cache: compileSdk >= 36 во всех плагинах (file_picker 8.x и др.
#     собираются против android-34, а AAR-metadata flutter_plugin_android_lifecycle
#     требует 36 — именно на этом падала сборка)
#   • Dart: регенерация drift-кода (local_db.g.dart) под актуальную версию drift
#   • Linux: системные зависимости (GTK, gstreamer для audioplayers_linux)
#
# Использование:  ./scripts/regen_native.sh   (из каталога client/flutter)

set -euo pipefail

cd "$(dirname "$0")/.."

PY="$(command -v python3 || command -v python)"

# Linux: системные зависимости нативной сборки
#  - gstreamer нужен audioplayers_linux
#  - libsecret-1 нужен flutter_secure_storage_linux
if [[ "$(uname -s)" == "Linux" && -x /usr/bin/apt-get ]]; then
  echo "==> Installing Linux build dependencies"
  sudo apt-get update -qq || true
  sudo apt-get install -y -qq clang cmake ninja-build pkg-config \
    libgtk-3-dev liblzma-dev libstdc++-12-dev \
    libgstreamer1.0-dev libgstreamer-plugins-base1.0-dev libunwind-dev \
    libgcrypt20-dev libsecret-1-dev \
    libayatana-appindicator3-dev libpulse-dev \
    >/dev/null || echo "!! apt install failed (continuing)"
fi

if [[ -n "${GITHUB_ENV:-}" ]]; then
  # CMake 4: старые cmake_minimum_required в firebase_cpp_sdk (Windows)
  echo "CMAKE_POLICY_VERSION_MINIMUM=3.5" >> "$GITHUB_ENV"
  # MSVC: плагины local_auth_windows/permission_handler_windows используют
  # устаревший <experimental/coroutine> — подавляем STL1011 через переменную CL
  if [[ "$(uname -s)" == MINGW* || "$(uname -s)" == MSYS* ]]; then
    echo 'CL=/D_SILENCE_EXPERIMENTAL_COROUTINE_DEPRECATION_WARNINGS' >> "$GITHUB_ENV"
  fi
fi

# SPM (Swift Package Manager) в связке с --no-codesign ломает iOS-сборку на CI
# (flutter/flutter#164317) — используем классический CocoaPods-флоу
flutter config --no-enable-swift-package-manager || true

echo "==> Generating native platform projects"
rm -rf android ios macos windows linux
flutter create . --platforms=android,ios,macos,windows,linux \
  --org com.charo --project-name charo_messenger
flutter pub get

# iOS: QR-сканеру (mobile_scanner) нужно описание использования камеры,
# иначе приложение падает при открытии камеры. Ключ добавляем в Info.plist
# (PlistBuddy есть только на macOS-раннерах — там и собирается iOS)
if [ -f ios/Runner/Info.plist ] && command -v /usr/libexec/PlistBuddy >/dev/null; then
  /usr/libexec/PlistBuddy -c "Add :NSCameraUsageDescription string Требуется для сканирования QR-кода собеседника (ЧАРО-ID)" ios/Runner/Info.plist 2>/dev/null \
    || /usr/libexec/PlistBuddy -c "Set :NSCameraUsageDescription Требуется для сканирования QR-кода собеседника (ЧАРО-ID)" ios/Runner/Info.plist
  # Телефонная книга (кто из друзей уже в ЧАРО)
  /usr/libexec/PlistBuddy -c "Add :NSContactsUsageDescription string Требуется, чтобы показать, кто из вашей телефонной книги уже в ЧАРО" ios/Runner/Info.plist 2>/dev/null \
    || /usr/libexec/PlistBuddy -c "Set :NSContactsUsageDescription Требуется, чтобы показать, кто из вашей телефонной книги уже в ЧАРО" ios/Runner/Info.plist
  echo 'patched ios/Runner/Info.plist (NSCameraUsageDescription, NSContactsUsageDescription)'
fi

# Linux: tray_manager использует устаревший app_indicator — гасим -Werror
# в макросе APPLY_STANDARD_SETTINGS корневого CMakeLists: он применяется
# и к раннеру, и ко всем нативным плагинам.
# Только на Linux: sed там GNU (на macOS у BSD sed другой синтаксис -i,
# и патч всё равно нужен лишь для Linux-сборки)
if [ "$(uname -s)" = "Linux" ] && [ -f linux/CMakeLists.txt ]; then
  sed -i 's/target_compile_options(${TARGET} PRIVATE -Wall -Werror)/target_compile_options(${TARGET} PRIVATE -Wall -Werror -Wno-error=deprecated-declarations)/' linux/CMakeLists.txt
  echo 'patched linux/CMakeLists.txt (APPLY_STANDARD_SETTINGS: -Wno-error=deprecated-declarations)'
fi

echo "==> Regenerating drift code (local_db.g.dart) for the resolved drift version"
dart run build_runner build --delete-conflicting-outputs

# Веб-ассеты drift (sqlite3.wasm + drift_worker.js) должны быть из того же
# релиза drift, что и зарезолвленный пакет. Скачиваем их здесь, потому что
# у CI интернет есть, а у песочницы разработчика — не всегда.
# Если сеть недоступна — остаются файлы из репозитория (запасной вариант).
echo "==> Syncing drift web assets (sqlite3.wasm + drift_worker.js)"
./scripts/fetch_drift_web_assets.sh \
  || echo "!! drift web assets not updated — falling back to files from the repo"

# Веб-сборка без этих файлов либо падает (drift), либо сыпет 404 (иконки)
echo "==> Verifying web/ assets"
web_missing=0
for f in web/sqlite3.wasm web/drift_worker.js web/favicon.ico web/icons/app_icon.png; do
  if [[ -s "$f" ]]; then
    echo "    ✅ $f ($(wc -c < "$f") bytes)"
  else
    echo "    ❌ $f is missing or empty"
    web_missing=1
  fi
done
if [[ "$web_missing" -ne 0 ]]; then
  echo "!! web/ assets are incomplete — the web build would break" >&2
  exit 1
fi

echo "==> Applying Charo patches"
"$PY" <<'EOF'
import os
import pathlib
import re

UTF8 = {'encoding': 'utf-8'}
flutter_dir = pathlib.Path('.').resolve()

# ── 1. Android: app/build.gradle.kts ──────────────────────────────────────
app_gradle = flutter_dir / 'android' / 'app' / 'build.gradle.kts'
c = app_gradle.read_text(**UTF8)
if 'isCoreLibraryDesugaringEnabled' not in c:
    c = c.replace(
        'compileOptions {',
        'compileOptions {\n        isCoreLibraryDesugaringEnabled = true',
    )
if 'coreLibraryDesugaring' not in c:
    if re.search(r'dependencies\s*\{', c):
        c = re.sub(
            r'(dependencies\s*\{)',
            r'\1\n    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")',
            c,
            count=1,
        )
    else:
        c = c.rstrip() + '\n\ndependencies {\n    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")\n}\n'
c = re.sub(
    r'applicationId\s*=\s*"[^"]+"',
    'applicationId = "com.charo.messenger"',
    c,
)
app_gradle.write_text(c, **UTF8)
print('patched android/app/build.gradle.kts')

# ── 2. Android: права + multicast + cleartext + альтернативные иконки ────
manifest = flutter_dir / 'android' / 'app' / 'src' / 'main' / 'AndroidManifest.xml'
m = manifest.read_text(**UTF8)
perms = []
for perm in [
    'android.permission.INTERNET',
    'android.permission.ACCESS_NETWORK_STATE',
    'android.permission.ACCESS_WIFI_STATE',
    'android.permission.CHANGE_WIFI_MULTICAST_STATE',
    'android.permission.POST_NOTIFICATIONS',
    'android.permission.READ_CONTACTS',
    'android.permission.RECORD_AUDIO',
    'android.permission.CAMERA',
    'android.permission.VIBRATE',
    'android.permission.ACCESS_FINE_LOCATION',
    'android.permission.ACCESS_COARSE_LOCATION',
    'android.permission.READ_MEDIA_IMAGES',
    'android.permission.READ_MEDIA_VIDEO',
]:
    if f'android:name="{perm}"' not in m:
        perms.append(f'<uses-permission android:name="{perm}" />')
if perms:
    m = m.replace(
        '<application',
        '\n'.join(perms) + '\n    <application',
        1,
    )
    print(f'patched AndroidManifest.xml (+{len(perms)} permissions)')

# Свои серверы (server-lite) часто поднимаются по http:// без TLS —
# например node server.js на компьютере или в локальной сети.
# Без этого флага Android 9+ блокирует такие запросы.
if 'usesCleartextTraffic' not in m:
    m = m.replace('<application', '<application android:usesCleartextTraffic="true"', 1)
    print('patched AndroidManifest.xml (cleartext for http servers)')

# Альтернативные иконки: activity-alias с MAIN/LAUNCHER, выключены по умолчанию.
# default — сама MainActivity, у альтернативных вариантов собственный alias.
ICON_ALIASES = {
    'dynamic': 'ic_launcher_dynamic',
    'premium': 'ic_launcher_premium',
    'dark': 'ic_launcher_dark',
    'emerald': 'ic_launcher_emerald',
    'sunset': 'ic_launcher_sunset',
    'aqua': 'ic_launcher_aqua',
    'retro': 'ic_launcher_retro',
}
if '.IconDynamic' not in m:
    aliases = ''.join(
        '        <activity-alias\n'
        f'            android:name=".Icon{key.capitalize()}"\n'
        '            android:enabled="false"\n'
        '            android:exported="true"\n'
        f'            android:icon="@mipmap/{icon}"\n'
        '            android:label="ЧАРО"\n'
        '            android:targetActivity=".MainActivity">\n'
        '            <intent-filter>\n'
        '                <action android:name="android.intent.action.MAIN" />\n'
        '                <category android:name="android.intent.category.LAUNCHER" />\n'
        '            </intent-filter>\n'
        '        </activity-alias>\n'
        for key, icon in ICON_ALIASES.items()
    )
    m = m.replace('</application>', aliases + '    </application>', 1)
    # print ASCII-only: на Windows-раннере консоль cp1252, кириллица в
    # stdout падает с UnicodeEncodeError
    print(f'patched AndroidManifest.xml (activity-alias x{len(ICON_ALIASES)})')
manifest.write_text(m, **UTF8)

# ── 2b. Android: иконки лончера ЧАРО (все плотности + adaptive) ──────────
import shutil as _shutil
res = flutter_dir / 'android' / 'app' / 'src' / 'main' / 'res'
launcher_src = flutter_dir / 'assets' / 'launcher'
copied = 0
for density in ['mdpi', 'hdpi', 'xhdpi', 'xxhdpi', 'xxxhdpi']:
    src_dir = launcher_src / f'mipmap-{density}'
    dst_dir = res / f'mipmap-{density}'
    dst_dir.mkdir(parents=True, exist_ok=True)
    for png in src_dir.glob('*.png'):
        _shutil.copyfile(png, dst_dir / png.name)
        copied += 1
# Adaptive-иконки (Android 8+): фон-градиент + foreground
anydpi = res / 'mipmap-anydpi-v26'
anydpi.mkdir(parents=True, exist_ok=True)
adaptive_pairs = [
    ('ic_launcher', 'ic_launcher_background_default', 'ic_launcher_foreground'),
    ('ic_launcher_dynamic', 'ic_launcher_background_dynamic', 'ic_launcher_dynamic_foreground'),
    ('ic_launcher_premium', 'ic_launcher_background_premium', 'ic_launcher_premium_foreground'),
    ('ic_launcher_dark', 'ic_launcher_background_dark', 'ic_launcher_dark_foreground'),
    ('ic_launcher_emerald', 'ic_launcher_background_emerald', 'ic_launcher_emerald_foreground'),
    ('ic_launcher_sunset', 'ic_launcher_background_sunset', 'ic_launcher_sunset_foreground'),
    ('ic_launcher_aqua', 'ic_launcher_background_aqua', 'ic_launcher_aqua_foreground'),
    ('ic_launcher_retro', 'ic_launcher_background_retro', 'ic_launcher_retro_foreground'),
]
for icon_name, bg_name, fg_name in adaptive_pairs:
    (anydpi / f'{icon_name}.xml').write_text(
        '<?xml version="1.0" encoding="utf-8"?>\n'
        '<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">\n'
        f'    <background android:drawable="@drawable/{bg_name}" />\n'
        f'    <foreground android:drawable="@mipmap/{fg_name}" />\n'
        '</adaptive-icon>\n', **UTF8)
drawable_dir = res / 'drawable'
drawable_dir.mkdir(parents=True, exist_ok=True)
gradients = {
    'ic_launcher_background_default': ('#2E5FE8', '#0B1220'),
    'ic_launcher_background_dynamic': ('#FF8A42', '#E52E71'),
    'ic_launcher_background_premium': ('#7B2CBF', '#F6AD55'),
    'ic_launcher_background_dark': ('#181A20', '#08090C'),
    'ic_launcher_background_emerald': ('#10B981', '#064E3B'),
    'ic_launcher_background_sunset': ('#C42F82', '#38124A'),
    'ic_launcher_background_aqua': ('#0891AD', '#052836'),
    'ic_launcher_background_retro': ('#F59E0B', '#78350F'),
}
for bg_name, (top, bottom) in gradients.items():
    (drawable_dir / f'{bg_name}.xml').write_text(
        '<?xml version="1.0" encoding="utf-8"?>\n'
        '<shape xmlns:android="http://schemas.android.com/apk/res/android"\n'
        '    android:shape="rectangle">\n'
        f'    <gradient android:angle="270" android:startColor="{top}" android:endColor="{bottom}" />\n'
        '</shape>\n', **UTF8)
print(f'patched launcher icons ({copied} PNG + adaptive XML)')

# ── 2c. Android: MainActivity.kt с каналом смены иконки ──────────────────
kt_dir = flutter_dir / 'android' / 'app' / 'src' / 'main' / 'kotlin' / 'com' / 'charo' / 'charo_messenger'
if kt_dir.exists():
    main_activity = kt_dir / 'MainActivity.kt'
    main_activity.write_text('''// © 2024-2026 Бутаев Алексей Юрьевич. All rights reserved. PROPRIETARY AND CONFIDENTIAL.
package com.charo.charo_messenger

import android.content.ComponentName
import android.content.pm.PackageManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private val channelName = "charo/app_icon"

    private val components = mapOf(
        "default" to "com.charo.charo_messenger.MainActivity",
        "dynamic" to "com.charo.charo_messenger.IconDynamic",
        "premium" to "com.charo.charo_messenger.IconPremium",
        "dark" to "com.charo.charo_messenger.IconDark",
        "emerald" to "com.charo.charo_messenger.IconEmerald",
        "sunset" to "com.charo.charo_messenger.IconSunset",
        "aqua" to "com.charo.charo_messenger.IconAqua",
        "retro" to "com.charo.charo_messenger.IconRetro",
    )

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "setIcon" -> {
                        val icon = call.argument<String>("icon") ?: "default"
                        try {
                            setAppIcon(icon)
                            result.success(true)
                        } catch (e: Exception) {
                            result.error("ICON_ERROR", e.message, null)
                        }
                    }
                    "getIcon" -> result.success(currentIcon())
                    else -> result.notImplemented()
                }
            }
    }

    private fun currentIcon(): String {
        val pm = packageManager
        for ((key, cls) in components) {
            val cn = ComponentName(packageName, cls)
            val state = pm.getComponentEnabledSetting(cn)
            if (state == PackageManager.COMPONENT_ENABLED_STATE_ENABLED ||
                state == PackageManager.COMPONENT_ENABLED_STATE_DEFAULT && key == "default"
            ) {
                return key
            }
        }
        return "default"
    }

    private fun setAppIcon(icon: String) {
        val pm = packageManager
        val selected = components[icon] ?: components["default"]
        for ((_, cls) in components) {
            val cn = ComponentName(packageName, cls)
            val newState = if (cls == selected) {
                PackageManager.COMPONENT_ENABLED_STATE_ENABLED
            } else {
                PackageManager.COMPONENT_ENABLED_STATE_DISABLED
            }
            pm.setComponentEnabledSetting(cn, newState, PackageManager.DONT_KILL_APP)
        }
    }
}
''', **UTF8)
    print('patched MainActivity.kt (app icon channel)')


# ── 3. iOS: usage descriptions + отключение подписи для CI ────────────────
plist = flutter_dir / 'ios' / 'Runner' / 'Info.plist'
if plist.exists():
    p = plist.read_text(**UTF8)
    keys = {
        'NSCameraUsageDescription': 'ЧАРО использует камеру для фото и видеозвонков.',
        'NSPhotoLibraryUsageDescription': 'ЧАРО использует фото для аватаров, стикеров и историй.',
        'NSPhotoLibraryAddUsageDescription': 'ЧАРО сохраняет изображения в вашу фототеку.',
        'NSMicrophoneUsageDescription': 'ЧАРО использует микрофон для голосовых сообщений и звонков.',
        'NSLocationWhenInUseUsageDescription': 'ЧАРО использует геолокацию для функции «Рядом».',
        # Контакты: поиск знакомых по номеру телефона (данные остаются на устройстве)
        'NSContactsUsageDescription': 'ЧАРО находит ваших знакомых по номеру телефона. Контакты не покидают устройство.',
        # Прямой режим: обмен сообщениями с устройствами в локальной сети
        'NSLocalNetworkUsageDescription': 'ЧАРО находит устройства поблизости и обменивается сообщениями напрямую, без сервера.',
    }
    inject = ''.join(
        f'\t<key>{k}</key>\n\t<string>{v}</string>\n'
        for k, v in keys.items()
        if f'<key>{k}</key>' not in p
    )
    if inject:
        p = p.replace('<dict>', '<dict>\n' + inject.rstrip('\n'), 1)
        plist.write_text(p, **UTF8)
        print('patched ios/Runner/Info.plist')

for cfg in ['Release.xcconfig', 'Debug.xcconfig']:
    xc = flutter_dir / 'ios' / 'Flutter' / cfg
    if xc.exists():
        t = xc.read_text(**UTF8)
        if 'CODE_SIGNING_ALLOWED' not in t:
            t += '\n// Charo CI: unsigned builds (no Apple Developer Team)\nCODE_SIGNING_ALLOWED=NO\nCODE_SIGNING_REQUIRED=NO\n'
            xc.write_text(t, **UTF8)
            print(f'patched ios/Flutter/{cfg}')

# ── 4. pub-cache: compileSdk >= 36 во всех плагинах ───────────────────────
pub_cache = pathlib.Path(os.environ.get('PUB_CACHE', os.path.expanduser('~/.pub-cache')))


def bump(mo):
    return f'{mo.group(1)}36' if int(mo.group(2)) < 36 else mo.group(0)


patched = 0
for root, _dirs, files in os.walk(pub_cache / 'hosted'):
    for name in files:
        if name not in ('build.gradle', 'build.gradle.kts'):
            continue
        path = pathlib.Path(root) / name
        try:
            g = path.read_text(**UTF8)
        except Exception:
            continue
        ng = re.sub(r'(compileSdk\s*[= ]\s*)(\d+)', bump, g)
        ng = re.sub(r'(compileSdkVersion\s+)(\d+)', bump, ng)
        if ng != g:
            path.write_text(ng, **UTF8)
            patched += 1
print(f'pub-cache gradle files patched: {patched}')
EOF

echo "==> Native projects are ready"
