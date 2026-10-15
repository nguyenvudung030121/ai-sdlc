# Pack: flutter — packages resolved after the last pubspec change.
pack_flutter_env() { # <app> <dir>
  local app="$1" dir="$2" cfg="$2/.dart_tool/package_config.json"
  [ -f "$dir/pubspec.yaml" ] || { skip "G0 ($app): no pubspec.yaml"; return 0; }
  command -v flutter >/dev/null 2>&1 || command -v fvm >/dev/null 2>&1 || { bad "G0 ($app): flutter not on PATH"; return 1; }
  if [ ! -f "$cfg" ]; then bad "G0 ($app): packages not resolved ⇒ cd $dir && flutter pub get"; return 1; fi
  if [ "$dir/pubspec.yaml" -nt "$cfg" ] || { [ -f "$dir/pubspec.lock" ] && [ "$dir/pubspec.lock" -nt "$cfg" ]; }; then
    bad "G0 ($app): pubspec changed after last pub get ⇒ cd $dir && flutter pub get"; return 1
  fi
  ok "G0 ($app): Flutter packages resolved"
}
