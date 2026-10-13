#!/usr/bin/env bash
# Build a clean CocoaPods path consumer without changing the SPM example or global Flutter config.
set -euo pipefail

if [[ "$(uname -s)" != Darwin ]]; then
  echo 'The CocoaPods consumer check requires macOS and Xcode.' >&2
  exit 2
fi
plugin_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
consumer_root="$(mktemp -d "${TMPDIR:-/tmp}/cyanbridge-pods.XXXXXX")"
cleanup() {
  local result=$?
  if [[ "$result" -eq 0 ]]; then
    rm -rf -- "$consumer_root"
  else
    echo "Failed CocoaPods consumer retained at: $consumer_root" >&2
  fi
}
trap cleanup EXIT

flutter create --no-pub --empty --platforms=ios --org=com.devsolux \
  --project-name=cyanbridge_pods_probe "$consumer_root/app"
python3 - "$plugin_root" "$consumer_root/app" <<'PY'
from pathlib import Path
import json
import re
import shutil
import sys

plugin, app = map(Path, sys.argv[1:])
manifest = app / 'pubspec.yaml'
text = manifest.read_text()
text, count = re.subn(r'^dependencies:\s*$', lambda _: 'dependencies:\n  flutter_cyanbridge:\n    path: ' + json.dumps(str(plugin)), text, count=1, flags=re.MULTILINE)
assert count == 1, 'Generated consumer has no dependencies section'
text, count = re.subn(r'^flutter:\s*$', 'flutter:\n  config:\n    enable-swift-package-manager: false', text, count=1, flags=re.MULTILINE)
assert count == 1, 'Generated consumer has no Flutter section'
manifest.write_text(text)

# Reuse the installed SDK's template; set the plugin's documented iOS minimum.
sdk = Path(shutil.which('flutter')).resolve().parent.parent
template = sdk / 'packages/flutter_tools/templates/cocoapods/Podfile-ios'
if not template.is_file():
    raise SystemExit('Put the Flutter SDK bin directory on PATH to locate its Podfile template.')
podfile, count = re.subn(r'^#?\s*platform :ios, [^\n]+$', "platform :ios, '15.0'", template.read_text(), count=1, flags=re.MULTILINE)
assert count == 1, 'Flutter Podfile template platform format changed'
(app / 'ios/Podfile').write_text(podfile)
project = app / 'ios/Runner.xcodeproj/project.pbxproj'
text, count = re.subn(r'IPHONEOS_DEPLOYMENT_TARGET = [^;]+;', 'IPHONEOS_DEPLOYMENT_TARGET = 15.0;', project.read_text())
assert count > 0, 'Generated consumer has no iOS deployment target'
project.write_text(text)
PY
cd "$consumer_root/app"
flutter pub get
flutter build ios --debug --no-codesign
flutter build ios --simulator --debug
python3 - "$plugin_root" <<'PY'
from pathlib import Path
import re
import sys

version = re.search(r'^version:\s*(\S+)', (Path(sys.argv[1]) / 'pubspec.yaml').read_text(), re.MULTILINE).group(1)
assert re.search(r'^  - flutter_cyanbridge \(' + re.escape(version) + r'\):?$', Path('ios/Podfile.lock').read_text(), re.MULTILINE), 'Consumer did not resolve the expected CyanBridge pod'
PY
echo 'Clean CocoaPods consumer passed device linking and Simulator build.'
