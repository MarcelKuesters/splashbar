#!/bin/bash
set -e
# The source lives next to this script, regardless of where the checkout is
# (e.g. ~/github/splashbar on this machine, any clone on a CI runner).
SRC="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# CI sets SPLASHBAR_APP to a writable location (the runner's workspace);
# locally the default /Applications is kept.
APP="${SPLASHBAR_APP:-/Applications/SplashBar.app}"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
# Compile all Swift source files
SRC_FILES=(
    "$SRC/ModelCatalog.swift"
    "$SRC/HuggingFaceDownloader.swift"
    "$SRC/DownloadManager.swift"
    "$SRC/BackupManager.swift"
    "$SRC/main.swift"
)
swiftc -O -swift-version 5 -target arm64-apple-macos26.4 -o "$APP/Contents/MacOS/SplashBar" "${SRC_FILES[@]}" -framework Cocoa
# Localized resources: Resources/<code>.lproj/Localizable.strings
rm -rf "$APP/Contents/Resources/"*.lproj
cp -R "$SRC/Resources/"*.lproj "$APP/Contents/Resources/"
cp "$SRC/Resources/AppIcon.icns" "$APP/Contents/Resources/"
# Bundled Splash runtime (optional): a release build may ship
# Resources/splash-versions/<version> as the app's standard version — it runs
# straight from the bundle. Absent -> the app downloads as before.
if [ -d "$SRC/Resources/splash-versions" ]; then
  # The bundle should ship exactly one Splash version — the newest one. More
  # than one in the local staging directory is stale test residue that bloats
  # every local install by hundreds of MB (the release pipeline stages exactly
  # one: CI fetches SPLASH_BUNDLE_VERSION into a git-clean checkout).
  staged_versions=$(find "$SRC/Resources/splash-versions" -mindepth 1 -maxdepth 1 -type d | wc -l | tr -d ' ')
  if [ "$staged_versions" -gt 1 ]; then
    echo "WARNING: Resources/splash-versions holds $staged_versions versions — only the newest belongs in the bundle; stale ones bloat every install." >&2
  fi
  rm -rf "$APP/Contents/Resources/splash-versions"
  ditto "$SRC/Resources/splash-versions" "$APP/Contents/Resources/splash-versions"
  # The release archives ship no `splash` wrapper (the app generates one per
  # download). The bundled standard runs straight from here, so its wrapper
  # must exist before signing — generated at build time, never at runtime
  # (writing into Contents would break the code-signature seal).
  for dir in "$APP/Contents/Resources/splash-versions"/*/; do
    if [ ! -x "${dir}splash" ]; then
      cat > "${dir}splash" <<'WRAPPER'
#!/bin/sh
DIR="$(cd "$(dirname "$0")" && pwd)"
export PYTHONDONTWRITEBYTECODE=1
exec "$DIR/python/bin/python3" -u "$DIR/install/launcher.py" "$@"
WRAPPER
      chmod 755 "${dir}splash"
    fi
  done
fi
cat > "$APP/Contents/Info.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
 <key>CFBundleIdentifier</key><string>local.splashbar</string>
 <key>CFBundleName</key><string>SplashBar</string>
 <key>CFBundleExecutable</key><string>SplashBar</string>
 <key>CFBundleIconFile</key><string>AppIcon</string>
 <key>CFBundlePackageType</key><string>APPL</string>
 <key>CFBundleShortVersionString</key><string>1.4.10</string>
 <key>CFBundleDevelopmentRegion</key><string>de</string>
 <key>CFBundleLocalizations</key><array>
  <string>de</string>
  <string>en</string>
  <string>fr</string>
  <string>es</string>
  <string>ja</string>
  <string>zh</string>
  <string>ru</string>
 </array>
 <key>LSMinimumSystemVersion</key><string>26.4</string>
 <key>LSUIElement</key><true/>
</dict></plist>
EOF
codesign --force -s - "$APP"
# Respect the app's "Launch at login" toggle: when the user has turned it off,
# do not (re)install or restart the agent — the app reconciles the file with
# the stored preference on its next start, and the running instance (which
# may have been started manually) is left untouched.
install="${SPLASHBAR_INSTALL:-1}"
launchAtLogin="$(defaults read local.splashbar launchAtLogin 2>/dev/null || true)"
if [ "$launchAtLogin" = "0" ]; then
  echo "Launch-at-login is disabled in the app settings; skipping the local.splashbar LaunchAgent."
elif [ "$install" != "1" ]; then
  echo "SPLASHBAR_INSTALL=0 — skipping LaunchAgent install (CI)."
else
cat > $HOME/Library/LaunchAgents/local.splashbar.plist <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
 <key>Label</key><string>local.splashbar</string>
 <key>ProgramArguments</key><array><string>$APP/Contents/MacOS/SplashBar</string></array>
 <key>RunAtLoad</key><true/>
 <key>KeepAlive</key><false/>
 <key>ProcessType</key><string>Interactive</string>
</dict></plist>
EOF
plutil -lint $HOME/Library/LaunchAgents/local.splashbar.plist
launchctl bootout gui/$(id -u)/local.splashbar 2>/dev/null || true
launchctl bootstrap gui/$(id -u) $HOME/Library/LaunchAgents/local.splashbar.plist
fi
# Keep the splash agent's RunAtLoad in sync with the same preference. The app
# is the controller of the splash executable, so the executable must not be
# launched separately by launchd at login when the app itself does not start.
# (The app self-heals the same key on every refresh; this covers the gap
# between the build and the app's next start, and files written by older
# builds.) Only the key is patched — the file holds the serve configuration,
# so it is never removed here. In external-agent (read-only) mode the splash
# executable belongs to someone else's LaunchAgent — like the app's own
# agentReadOnly guard (main.swift), the script leaves that plist untouched.
agentReadOnly="$(defaults read local.splashbar agentReadOnly 2>/dev/null || true)"
if [ "$agentReadOnly" = "1" ]; then
  echo "External-agent (read-only) mode: not touching the splash agent's RunAtLoad."
else
  agentPlist="$(defaults read local.splashbar agentPlistPath 2>/dev/null || true)"
  if [ -z "$agentPlist" ]; then
    agentLabel="$(defaults read local.splashbar launchdLabel 2>/dev/null || true)"
    [ -z "$agentLabel" ] && agentLabel="local.llm.splash"
    agentPlist="$HOME/Library/LaunchAgents/$agentLabel.plist"
  fi
  agentPlist="${agentPlist/#\~/$HOME}"
  if [ -f "$agentPlist" ]; then
    if [ "$launchAtLogin" = "0" ]; then runAtLoad=false; else runAtLoad=true; fi
    if /usr/libexec/PlistBuddy -c "Print :RunAtLoad" "$agentPlist" >/dev/null 2>&1; then
      /usr/libexec/PlistBuddy -c "Set :RunAtLoad $runAtLoad" "$agentPlist"
    else
      /usr/libexec/PlistBuddy -c "Add :RunAtLoad bool $runAtLoad" "$agentPlist"
    fi
    echo "Splash agent $agentPlist: RunAtLoad=$runAtLoad"
  fi
fi
echo BUILD_OK
