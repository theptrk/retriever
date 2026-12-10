#!/usr/bin/env python3
"""Check macOS archive identity/resources; signing and upload are separate checks."""
import json
import plistlib
from pathlib import Path
import sys

archive = Path(sys.argv[1])
expected = json.loads((Path(__file__).resolve().parents[1] / 'Release/expected-archive.json').read_text())
apps = list((archive / 'Products/Applications').glob('*.app'))
assert len(apps) == 1, 'Expected exactly one archived app'
contents = apps[0] / 'Contents'
info = plistlib.loads((contents / 'Info.plist').read_bytes())
observed = {
    'bundle_id': info['CFBundleIdentifier'],
    'display_name': info.get('CFBundleDisplayName', info['CFBundleName']),
    'version': info['CFBundleShortVersionString'],
    'build': info['CFBundleVersion'],
    'extension_bundle_ids': [],
}
assert observed == expected, (observed, expected)
assert not list(contents.rglob('*.appex')), 'Unexpected extensions'
assert (contents / 'Resources/PrivacyInfo.xcprivacy').exists(), 'Missing privacy manifest'
assert (contents / 'Resources/Assets.car').exists(), 'Missing app icon assets'
assert (contents / 'MacOS/Retriever').exists(), 'Missing executable'
print(json.dumps({'identity_and_resources': 'passed', **observed}, indent=2))
