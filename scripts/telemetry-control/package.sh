#!/usr/bin/env bash
# Deterministic standalone KernelSU archive. Never installs or contacts a device.
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../.." && pwd)
OUT=${1:-"$ROOT/dist"}
mkdir -p "$OUT"
python3 - "$ROOT" "$OUT" <<'PY'
import hashlib, pathlib, sys, zipfile
root, out = map(pathlib.Path, sys.argv[1:])
module=root/'kernelsu-modules/a8-telemetry-control'
version=dict(line.split('=',1) for line in (module/'module.prop').read_text().splitlines())['version']
assets=['module.prop','targets.tsv','helper.dex','backend.sh','package-command.sh','ctl.sh','action.sh','service.sh','uninstall.sh','customize.sh','README.md','THIRD_PARTY_NOTICES.md','LICENSE.TelemetryCleaner','LICENSE']
archive=out/f'a8-telemetry-control-{version}.zip'
with zipfile.ZipFile(archive,'w',zipfile.ZIP_DEFLATED) as z:
    for name in sorted(assets):
        p=module/name
        assert p.is_file() and not p.is_symlink(), name
        info=zipfile.ZipInfo(name, (2026,12,10,0,0,0))
        info.compress_type=zipfile.ZIP_DEFLATED
        info.create_system=3
        info.external_attr=((0o100755 if name.endswith('.sh') else 0o100644)<<16)
        z.writestr(info, p.read_bytes())
with zipfile.ZipFile(archive) as z:
    assert z.testzip() is None
    assert sorted(z.namelist())==sorted(assets)
    assert all('/' not in n and '..' not in n for n in z.namelist())
    assert z.read('helper.dex')[:8]==b'dex\n039\x00'
checksum=hashlib.sha256(archive.read_bytes()).hexdigest()
(archive.with_suffix('.zip.sha256')).write_text(f'{checksum}  {archive.name}\n')
print(f'{archive}\nSHA256 {checksum}\nZIP verified: flat root, fixed assets, no state/snapshots, DEX039')
PY
