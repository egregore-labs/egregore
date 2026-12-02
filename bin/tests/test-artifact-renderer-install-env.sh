#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
TMP_ROOT="$(mktemp -d -t artifact-renderer-install-env-XXXXXX)"
trap 'rm -rf "$TMP_ROOT"' EXIT
FIXTURE="$TMP_ROOT/instance"
SHIMS="$TMP_ROOT/shims"
mkdir -p "$FIXTURE/bin/lib/artifact-renderer" "$SHIMS"
cp "$ROOT/bin/artifact-renderer-install.sh" "$ROOT/bin/node-run.sh" "$FIXTURE/bin/"
cp "$ROOT/bin/lib/artifact-renderer/"*.json "$FIXTURE/bin/lib/artifact-renderer/"
VERSION="$(python3 -c 'import json, sys
print(json.load(open(sys.argv[1]))["dependencies"]["egregore-artifacts"])' "$FIXTURE/bin/lib/artifact-renderer/dependencies.json")"

cat > "$SHIMS/npm" <<SH
#!/usr/bin/env bash
set -euo pipefail
if [ "\${1:-}" = "--version" ]
then
  echo 12.0.0
  exit 0
fi
if [ -n "\${npm_config_allow_scripts:-}\${NPM_CONFIG_ALLOW_SCRIPTS:-}" ]
then
  echo "npm error code EALLOWSCRIPTS" >&2
  exit 1
fi
prefix=""
while [ "\$#" -gt 0 ]
do
  if [ "\$1" = "--prefix" ]
  then
    prefix="\$2"
    shift
  fi
  shift
done
package="\$prefix/node_modules/egregore-artifacts"
mkdir -p "\$package/bin"
printf '{"name":"egregore-artifacts","version":"$VERSION"}\n' > "\$package/package.json"
printf 'process.exit(0)\n' > "\$package/bin/cli.js"
SH
cat > "$SHIMS/node" <<SH
#!/usr/bin/env bash
if [ "\$*" = "-p process.execPath" ]
then
  echo "$SHIMS/node"
  exit 0
fi
exec "$(command -v node)" "\$@"
SH
chmod +x "$SHIMS/npm" "$SHIMS/node"

if ! env PATH="$SHIMS:$PATH" \
  npm_config_allow_scripts=@anthropic-ai/claude-code \
  NPM_CONFIG_ALLOW_SCRIPTS=@anthropic-ai/claude-code \
  bash "$FIXTURE/bin/artifact-renderer-install.sh" --root "$FIXTURE" >"$TMP_ROOT/out" 2>"$TMP_ROOT/err"
then
  cat "$TMP_ROOT/err" >&2
  echo "FAIL: inherited npm allow-scripts settings broke the renderer install" >&2
  exit 1
fi
grep -Fq "Artifact renderer $VERSION installed" "$TMP_ROOT/out"
bash "$FIXTURE/bin/artifact-renderer-install.sh" --root "$FIXTURE" --check >/dev/null

echo "PASS: renderer install ignores npm allow-scripts settings inherited from npx"
