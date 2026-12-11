#!/usr/bin/env python3
"""Verify bundled vendor SDK files against their SHA-256 inventory."""
import hashlib
import json
from pathlib import Path
import sys

root = Path(__file__).resolve().parent.parent
expected = json.loads((root / 'vendor-sdk-provenance.json').read_text())
changed = []
actual = {str(p.relative_to(root)) for p in (root / 'ios/flutter_cyanbridge/Vendor/QCSDK.framework').rglob('*') if p.is_file()}
actual.update(str(p.relative_to(root)) for p in (root / 'android/vendor').rglob('*') if p.is_file())
changed.extend(sorted(actual - expected.keys()))
for name, digest in expected.items():
    path = root / name
    if not path.is_file() or hashlib.sha256(path.read_bytes()).hexdigest() != digest:
        changed.append(name)
if changed:
    sys.exit('Vendor SDK integrity FAILED:\n' + '\n'.join(changed))
print(f'Vendor SDK integrity verified: {len(expected)} files.')
