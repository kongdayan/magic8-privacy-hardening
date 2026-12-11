#!/usr/bin/env python3
"""Host-only model tests; replace the Binder adapter in a temporary module copy.
No adb, device, su, network or Android command is used.
"""
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
PACKAGE = 'com.hihonor.android.UEInfoCheck'
OTHER = 'com.miui.analytics'
MOCK = r'''#!/usr/bin/env python3
import json, pathlib, sys
p=pathlib.Path(__file__).with_name('fixture.json')
s=json.loads(p.read_text()); a=sys.argv[1:]; key=a[2]+':'+a[1]
def save(): p.write_text(json.dumps(s))
if key not in s['rows']: sys.exit(1)
r=s['rows'][key]
s['calls'].append(a); save()
if a[0]=='inspect':
 if s.get('read_failure'): sys.exit(1)
 if s.get('malformed'): print('0\t1\t0\t0\tBAD\t1001\t1\t1'); sys.exit(0)
 print('\t'.join(map(str,r))); sys.exit(0)
if a[0]=='set':
 if (str(r[0]),r[4],str(r[3])) != (a[4],a[5],a[6]) or r[1]!=1 or r[2]!=0: sys.exit(1)
 if s.get('set_failure'): sys.exit(1)
 if not s.get('set_lie'): r[3]=int(a[3])
 save()
 if s.get('set_then_fail'): sys.exit(1)
 print('\t'.join(map(str,r))); sys.exit(0)
if a[0]=='expect':
 sys.exit(0 if [str(r[0]),r[4],str(r[3]),str(r[1]),str(r[2])] == a[3:] else 1)
if a[0] in ('uninstall','install'):
 if s.get('package_failure'): sys.exit(1)
 if not s.get('package_lie'):
  r[1]=0 if a[0]=='uninstall' else 1
  r[3]=0 # Model PackageManager resetting the per-user enabled setting.
 save()
 if s.get('package_then_fail'): sys.exit(1)
 print('Success'); sys.exit(0)
sys.exit(1)
'''

class Transactions(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.base = Path(self.tmp.name)
        self.mod = self.base / 'module'
        shutil.copytree(ROOT / 'kernelsu-modules/a8-telemetry-control', self.mod)
        self.data = self.base / 'state'
        ctl = self.mod / 'ctl.sh'
        ctl.write_text(ctl.read_text().replace('DATA=/data/adb/a8-telemetry-control', 'DATA=' + str(self.data)))
        # Adapter replacements are only in this temporary copy, never a production override.
        (self.mod / 'mock.py').write_text(MOCK)
        (self.mod / 'backend.sh').write_text('#!/bin/sh\nexec python3 "${0%/*}/mock.py" "$@"\n')
        (self.mod / 'package-command.sh').write_text('#!/bin/sh\nexec python3 "${0%/*}/mock.py" "$@"\n')
        self.bin = self.base / 'bin'; self.bin.mkdir()
        for tool in ('id', 'stat', 'sync'):
            f = self.bin / tool
            f.write_text('#!/bin/sh\necho 0\n'); f.chmod(0o755)
        self.env = dict(os.environ, PATH=str(self.bin) + os.pathsep + os.environ['PATH'])
        self.fixture = {'rows': {'0:' + PACKAGE: self.row(), '0:' + OTHER: self.row(uid=10234)}, 'calls': []}
        self.save()

    def row(self, enabled=0, installed=1, serial=0, uid=1001, system=1):
        return [serial, installed, 0, enabled, 'a'*64, uid, system, 123]
    def save(self): (self.mod / 'fixture.json').write_text(json.dumps(self.fixture))
    def reload(self): self.fixture = json.loads((self.mod / 'fixture.json').read_text())
    def runctl(self, *args, ok=True):
        result = subprocess.run(['sh', str(self.mod / 'ctl.sh'), *args], env=self.env, text=True, capture_output=True)
        self.reload()
        self.assertEqual(result.returncode, 0 if ok else 1, result.stdout + result.stderr)
        return result.stdout
    def single(self, op, *flags, ok=True):
        return self.runctl(op, '--package', PACKAGE, *flags, ok=ok)
    def writes(self): return [c for c in self.fixture['calls'] if c[0] in ('set', 'uninstall', 'install')]
    def original(self): return (self.data / ('0.' + PACKAGE + '.original'))
    def journal(self): return (self.data / ('0.' + PACKAGE + '.journal'))
    def uninstall(self, ok=True):
        return self.single('uninstall-user', '--user', '0', '--allow-system-uninstall', ok=ok)

    def test_raw_default_and_enabled_restore_exactly(self):
        for raw in (0, 1):
            with self.subTest(raw=raw):
                if self.data.exists(): shutil.rmtree(self.data)
                self.fixture['rows']['0:' + PACKAGE][3] = raw; self.save()
                self.single('apply'); original = self.original().read_bytes()
                self.assertEqual(self.fixture['rows']['0:' + PACKAGE][3], 3)
                self.single('apply'); self.assertEqual(self.original().read_bytes(), original)
                self.single('restore'); self.assertEqual(self.fixture['rows']['0:' + PACKAGE][3], raw)
                self.single('restore'); self.single('apply'); self.single('restore')
                self.assertEqual(self.original().read_bytes(), original)

    def test_preexisting_disabled_not_owned(self):
        for raw in (2, 3, 4):
            self.fixture['rows']['0:' + PACKAGE][3] = raw; self.save()
            self.single('apply'); self.single('restore')
            self.assertFalse(self.original().exists()); self.assertEqual(self.writes(), [])

    def test_missing_hidden_and_malformed_fail_closed(self):
        for field, value in ((1, 0), (2, 1)):
            self.fixture['rows']['0:' + PACKAGE] = self.row(); self.fixture['rows']['0:' + PACKAGE][field] = value; self.save()
            self.single('apply', ok=False); self.assertEqual(self.writes(), [])
        self.fixture['malformed'] = True; self.save()
        self.single('apply', ok=False); self.assertEqual(self.writes(), [])

    def test_exact_allowlist_and_unknown_group(self):
        for package in ('com.android.phone', 'com.hihonor.systemmanager', PACKAGE + '.extra', '../foo', 'com.google.android.gms'):
            self.runctl('apply', '--package', package, ok=False)
        self.runctl('apply', '--group', 'bad', ok=False)
        self.runctl('apply', '--user', '0;id', ok=False)
        self.assertEqual(self.writes(), [])

    def test_nonzero_setter_after_effect_and_retry(self):
        self.fixture['set_then_fail'] = True; self.save()
        self.single('apply', ok=False)
        self.assertIn('pending', self.journal().read_text()); before=self.original().read_bytes()
        self.fixture.pop('set_then_fail'); self.save()
        self.single('restore'); self.assertEqual(self.fixture['rows']['0:' + PACKAGE][3], 0)
        self.single('apply'); self.assertEqual(self.original().read_bytes(), before)

    def test_setter_failure_and_lying_success(self):
        for failure in ('set_failure', 'set_lie'):
            self.fixture[failure] = True; self.save()
            self.single('apply', ok=False); self.assertIn('pending', self.journal().read_text())
            self.fixture.pop(failure); self.save()
        self.single('apply'); self.single('restore')

    def test_restore_conflicts_serial_identity_external_state(self):
        self.single('apply'); initial=list(self.fixture['rows']['0:' + PACKAGE]); writes=len(self.writes())
        for field, value in ((0, 99), (4, 'b'*64), (3, 1), (1, 0), (2, 1), (5, 1002), (6, 0), (7, 124)):
            self.fixture['rows']['0:' + PACKAGE]=list(initial); self.fixture['rows']['0:' + PACKAGE][field]=value; self.save()
            self.single('restore', ok=False); self.assertEqual(len(self.writes()), writes)
        self.fixture['rows']['0:' + PACKAGE]=initial; self.save(); self.single('restore')

    def test_orphan_snapshot_never_overwritten(self):
        self.single('apply'); self.single('restore'); original=self.original().read_bytes()
        self.journal().unlink() # crash after a snapshot, or damaged/missing journal
        self.fixture['rows']['0:' + PACKAGE][3]=1; self.save()
        self.single('apply', ok=False); self.assertEqual(self.original().read_bytes(), original)

    def test_wrong_or_empty_journal_refused(self):
        self.single('apply'); before=len(self.writes())
        self.journal().write_text('garbage\n')
        self.single('restore', ok=False); self.single('apply', ok=False)
        self.assertEqual(len(self.writes()), before)

    def test_explicit_other_user_and_user_serial(self):
        self.fixture['rows']['10:' + PACKAGE]=self.row(serial=77); self.save()
        self.single('apply', '--user', '10')
        self.assertEqual(self.fixture['rows']['0:' + PACKAGE][3], 0)
        self.assertEqual(self.fixture['rows']['10:' + PACKAGE][3], 3)
        self.single('restore', '--user', '10')

    def test_single_package_uninstall_guards_and_keep_data_restore(self):
        self.single('uninstall-user', ok=False)
        self.single('uninstall-user', '--user', '0', ok=False)
        self.runctl('uninstall-user', '--group', 'HONOR', '--user', '0', '--allow-system-uninstall', ok=False)
        self.assertEqual(self.writes(), [])
        self.fixture['rows']['0:' + PACKAGE][3] = 2; self.save()
        self.uninstall(); snapshot=self.original().read_bytes()
        self.assertEqual(self.fixture['rows']['0:' + PACKAGE][1], 0)
        self.uninstall() # idempotent
        self.single('restore-install')
        self.assertEqual(self.fixture['rows']['0:' + PACKAGE][1:4], [1, 0, 2])
        self.assertEqual(self.original().read_bytes(), snapshot)
        self.single('restore-install'); self.single('apply')
        self.assertEqual(self.fixture['rows']['0:' + PACKAGE][3], 2)

    def test_non_system_uninstall_refused(self):
        self.fixture['rows']['0:' + PACKAGE][6] = 0; self.save()
        self.uninstall(ok=False); self.assertEqual(self.writes(), [])

    def test_uninstall_nonzero_after_effect_recovers(self):
        self.fixture['package_then_fail']=True; self.save()
        self.uninstall(ok=False); self.assertIn('pending', self.journal().read_text())
        self.fixture.pop('package_then_fail'); self.save()
        self.single('restore-install'); self.assertEqual(self.fixture['rows']['0:' + PACKAGE][1], 1)

    def test_uninstall_lying_success_not_committed(self):
        self.fixture['package_lie']=True; self.save()
        self.uninstall(ok=False); self.assertNotIn('active', self.journal().read_text())
        self.fixture.pop('package_lie'); self.save(); self.single('restore-install')
        self.assertEqual(self.fixture['rows']['0:' + PACKAGE][1], 1)

    def test_restore_install_resumes_after_command_failure(self):
        self.fixture['rows']['0:' + PACKAGE][3]=4; self.save(); self.uninstall()
        self.fixture['package_then_fail']=True; self.save()
        self.single('restore-install', ok=False); self.assertIn('installed', self.journal().read_text())
        self.fixture.pop('package_then_fail'); self.save(); self.single('restore-install')
        self.assertEqual(self.fixture['rows']['0:' + PACKAGE][3], 4)

    def test_lock_and_boot_independent(self):
        self.runctl('enable-boot'); self.assertTrue((self.data/'boot-enabled').exists())
        self.runctl('disable-boot'); self.assertFalse((self.data/'boot-enabled').exists()); self.assertEqual(self.writes(), [])
        (self.data/'lock').mkdir(); self.single('apply', ok=False); self.assertEqual(self.writes(), [])

    def test_toggle_is_disable_restore_not_uninstall(self):
        # Other Honor packages are missing: command reports partial failures but changes the known package.
        self.runctl('toggle', ok=False); self.assertEqual(self.fixture['rows']['0:' + PACKAGE][3], 3)
        self.runctl('toggle', ok=False); self.assertEqual(self.fixture['rows']['0:' + PACKAGE][3], 0)
        self.assertTrue(all(c[0]=='set' for c in self.writes()))

    def test_upgrade_assets_preserve_external_snapshot(self):
        self.single('apply'); old=self.original().read_bytes()
        # Replace immutable assets as an upgrade would. State is outside module dir.
        shutil.copy(ROOT/'kernelsu-modules/a8-telemetry-control/targets.tsv', self.mod/'targets.tsv')
        self.single('restore'); self.assertEqual(self.original().read_bytes(), old)

class Assets(unittest.TestCase):
    def test_compiled_allowlists_match_directory(self):
        import re
        module=ROOT/'kernelsu-modules/a8-telemetry-control'
        packages={line.split('\t')[1] for line in (module/'targets.tsv').read_text().splitlines() if not line.startswith('#')}
        self.assertEqual(len(packages), 18)
        java=(ROOT/'scripts/telemetry-control/TelemetryControl.java').read_text()
        java_packages=set(re.findall(r'"((?:com|cn)\.[A-Za-z0-9_.]+)"', java))
        self.assertEqual(packages, java_packages)
        for asset in ('ctl.sh','package-command.sh'):
            values=set(re.findall(r'(?:com|cn)\.[A-Za-z0-9_.]+', (module/asset).read_text()))
            self.assertEqual(packages, values)
        self.assertEqual((module/'helper.dex').read_bytes()[:8], b'dex\n039\x00')
        command=(module/'package-command.sh').read_text()
        self.assertIn('uninstall -k --user "$3" --versionCode "$4" "$2"', command)
        self.assertNotIn('force-stop', command)
        self.assertIn('pkg, target, 1, user, null', java)

    def test_installer_preserves_state_and_never_runs_hooks(self):
        with tempfile.TemporaryDirectory() as folder:
            base=Path(folder); source=base/'source'; dest=base/'installed'
            shutil.copytree(ROOT/'kernelsu-modules/a8-telemetry-control', source)
            marker=base/'unexpected-hook'
            for hook in ('service.sh','action.sh','uninstall.sh'):
                (source/hook).write_text('#!/bin/sh\ntouch '+str(marker)+'\n')
            dest.mkdir(); (dest/'disable').touch()
            installer=base/'install.sh'
            installer.write_text((ROOT/'scripts/telemetry-control/install-module.sh').read_text().replace('DEST=/data/adb/modules/a8-telemetry-control','DEST='+str(dest)))
            binaries=base/'bin'; binaries.mkdir()
            (binaries/'id').write_text('#!/bin/sh\necho 0\n'); (binaries/'id').chmod(0o755)
            env=dict(os.environ, PATH=str(binaries)+os.pathsep+os.environ['PATH'])
            for _ in range(2):
                result=subprocess.run(['sh',str(installer),str(source)],env=env,capture_output=True,text=True)
                self.assertEqual(result.returncode,0,result.stdout+result.stderr)
                self.assertTrue((dest/'disable').exists()); self.assertFalse(marker.exists())
            self.assertFalse((dest/'state').exists())

if __name__ == '__main__': unittest.main(verbosity=2)
