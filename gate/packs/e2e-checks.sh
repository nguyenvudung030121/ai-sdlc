# E2E environment checks for the mobile packs. Each prints why it is not ready and returns non-zero.
# (Defined here, loaded with the other packs, so android.sh / ios.sh / flutter.sh stay about env + migrations.)

pack_android_e2e_check() { # <app> <dir>
  command -v adb >/dev/null 2>&1 || { echo "adb not found — install Android platform-tools"; return 1; }
  adb devices 2>/dev/null | awk 'NR>1 && $2=="device"{f=1} END{exit !f}' || { echo "no Android device/emulator online (adb devices) — start an emulator"; return 1; }
}

pack_ios_e2e_check() { # <app> <dir>
  command -v xcrun >/dev/null 2>&1 || { echo "xcrun not found — install Xcode"; return 1; }
  xcrun simctl list devices booted 2>/dev/null | grep -q Booted || { echo "no booted iOS simulator — boot one (xcrun simctl boot <device>)"; return 1; }
}

pack_flutter_e2e_check() { # <app> <dir>
  local ok=1
  if command -v adb >/dev/null 2>&1 && adb devices 2>/dev/null | awk 'NR>1 && $2=="device"{f=1} END{exit !f}'; then ok=0; fi
  if [ "$ok" = 1 ] && command -v xcrun >/dev/null 2>&1 && xcrun simctl list devices booted 2>/dev/null | grep -q Booted; then ok=0; fi
  [ "$ok" = 0 ] || { echo "no running Android emulator or booted iOS simulator for integration_test — start one"; return 1; }
}
