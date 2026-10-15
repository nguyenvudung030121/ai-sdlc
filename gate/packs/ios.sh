# Pack: ios — Xcode toolchain present; CocoaPods in sync with Podfile.lock.
pack_ios_env() { # <app> <dir>
  local app="$1" dir="$2"
  command -v xcodebuild >/dev/null 2>&1 || { bad "G0 ($app): xcodebuild not found"; return 1; }
  if [ -f "$dir/Podfile" ]; then
    if [ ! -f "$dir/Pods/Manifest.lock" ]; then bad "G0 ($app): Pods not installed ⇒ cd $dir && pod install"; return 1; fi
    if ! cmp -s "$dir/Podfile.lock" "$dir/Pods/Manifest.lock"; then bad "G0 ($app): Pods out of sync with Podfile.lock ⇒ cd $dir && pod install"; return 1; fi
  fi
  ok "G0 ($app): Xcode toolchain ready"
}
