"""Run real packagers in empty fixtures: invalid versions must fail before writes."""
from pathlib import Path
import os
import subprocess
import sys
import tempfile

root = Path(__file__).resolve().parents[1]
for opt in ([], ['-O']):
    for version in ('../../tmp/evil', '4.25.0/../../evil', r'4.25.0\evil', '', 'x:y'):
        for kit in (False, True):
            with tempfile.TemporaryDirectory() as td:
                base = Path(td)
                if kit:
                    script = base / 'tools/samba_android/package-server-release.py'
                    source = root / 'build/tools/samba_android/package-server-release.py'
                    config = base / 'dist/android-arm64-size/source-version.txt'
                else:
                    script = base / 'scripts/package_module.py'
                    source = root / 'scripts/package_module.py'
                    config = base / 'module.prop'
                script.parent.mkdir(parents=True)
                config.parent.mkdir(parents=True, exist_ok=True)
                script.write_bytes(source.read_bytes())
                config.write_text(version if kit else 'version=' + version, encoding='utf8')
                result = subprocess.run([sys.executable, *opt, str(script)],
                    capture_output=True, text=True, env=dict(os.environ, USERPROFILE=td))
                assert result.returncode != 0 and 'Invalid' in result.stderr, result.stderr
                assert not list(base.rglob('*.zip'))
                assert not (base / 'sha256sum.txt').exists()
print('PASS both packagers reject invalid versions before writes, normal and -O')

# Exercise actual successful packaging with synthetic runtime bytes and stray artifacts.
import zipfile
with tempfile.TemporaryDirectory() as td:
    base = Path(td)
    script = base / 'scripts/package_module.py'
    script.parent.mkdir()
    script.write_bytes((root / 'scripts/package_module.py').read_bytes())
    for name in ('module.prop', 'action.sh', 'control.sh', 'customize.sh', 'diagnose.sh',
                 'hotinstall.sh', 'network_watch.sh', 'notify.sh', 'service.sh', 'uninstall.sh', 'README.md', 'LICENSE'):
        (base / name).write_text('version=fixture' if name == 'module.prop' else 'fixture')
    for folder in ('bin', 'META-INF', 'webroot', 'docs'):
        (base / folder).mkdir()
    (base / 'webroot/index.html').write_text('fixture')
    for name in ('webroot/.DS_Store', 'webroot/__pycache__/cache.pyc', 'bin/stray.pyo'):
        p = base / name
        p.parent.mkdir(parents=True, exist_ok=True)
        p.write_bytes(b'not runtime')
    result = subprocess.run([sys.executable, str(script)], capture_output=True, text=True)
    assert result.returncode == 0, result.stderr
    wrapper = base / 'fault.py'
    wrapper.write_text("import runpy, zipfile\nread=zipfile.ZipFile.read\ndef damaged(self,name,*a,**k):\n data=read(self,name,*a,**k)\n return b'corrupt' if name=='README.md' else data\nzipfile.ZipFile.read=damaged\nrunpy.run_path(" + repr(str(script)) + ",run_name='__main__')\n")
    for opt in ([], ['-O']):
        bad = subprocess.run([sys.executable, *opt, str(wrapper)], capture_output=True, text=True)
        assert bad.returncode != 0 and 'hash mismatch' in bad.stderr, bad.stderr
    with zipfile.ZipFile(base / 'dist/smbdwebui-fixture.zip') as z:
        assert 'webroot/index.html' in z.namelist()
        assert all(n not in z.namelist() and n not in z.read('sha256sum.txt').decode()
                   for n in ('webroot/.DS_Store', 'webroot/__pycache__/cache.pyc', 'bin/stray.pyo'))
print('PASS module ZIP and hash manifest exclude development artifacts')
