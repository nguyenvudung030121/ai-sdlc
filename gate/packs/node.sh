# Pack: node — every declared dependency is installed.
pack_node_env() { # <app> <dir>
  local app="$1" dir="$2"
  [ -f "$dir/package.json" ] || { skip "G0 ($app): no package.json in $dir"; return 0; }
  if [ ! -d "$dir/node_modules" ]; then bad "G0 ($app): node_modules missing ⇒ cd $dir && npm install"; return 1; fi
  local missing
  missing="$(cd "$dir" && node -e '
    const p=require("./package.json");const fs=require("fs");
    const deps=Object.keys({...(p.dependencies||{}),...(p.devDependencies||{})});
    console.log(deps.filter(d=>!fs.existsSync("node_modules/"+d)).join(" "))' 2>/dev/null)"
  if [ -n "$missing" ]; then bad "G0 ($app): declared but not installed: $missing ⇒ cd $dir && npm install"; return 1; fi
  ok "G0 ($app): all declared packages installed"
}
