"""Create the reproducible build kit only after exact server/client bytes pass."""
from pathlib import Path
import json, hashlib, os, zipfile, argparse, re

root = Path(__file__).resolve().parents[2]
out = root / 'dist/android-arm64'
parser = argparse.ArgumentParser()
parser.add_argument('--profile', choices=('standard', 'size'), default='size')
profile = parser.parse_args().profile
suffix = 'logfix3'
if profile == 'size':
    out = root / 'dist/android-arm64-size'
    suffix = 'logfix3-lto'
cache = Path(os.environ['USERPROFILE']) / 'SambaAndroidBuild'
version = (out / 'source-version.txt').read_text(encoding='utf-8').strip()
if not re.fullmatch(r'[0-9]+\.[0-9]+\.[0-9]+[A-Za-z0-9._-]*', version):
    raise SystemExit('Invalid Samba version; refusing to package.')
metadata = json.loads((out / 'build-metadata.json').read_text(encoding='utf-8'))
if (metadata.get('ndk') != 'r30' or metadata.get('ndk_revision') != '30.0.16248370'
        or metadata.get('android_api') != 28 or metadata.get('build_scope') != 'all'
        or metadata.get('build_profile') != profile or metadata.get('samba_version') != version):
    raise SystemExit('Build all binaries with the current NDK r30 script before packaging this kit.')
names = ['smbclient', 'smbd', 'samba-dcerpcd', 'rpcd_classic', 'rpcd_lsad', 'rpcd_winreg']
hashes = {n: hashlib.sha256((out/n).read_bytes()).hexdigest() for n in names}
if metadata.get('source_commit') != '90457660b180e435e95dd0a1f46c6aa63b50af50' or not metadata.get('arc4random_compat','').startswith('stateless-getrandom-v1'):
    raise SystemExit('Incorrect source or r30 compatibility metadata')
server = json.loads((out/'server-functional-test-report.json').read_text(encoding='utf-8'))
client = json.loads((out/'functional-test-report.json').read_text(encoding='utf-8'))
if not (server.get('success') and client.get('success')):
    raise SystemExit('Functional tests did not pass; refusing to package.')
if client.get('binary_sha256') != hashes['smbclient']:
    raise SystemExit('Client test hash mismatch; refusing to package.')
if any(server.get('binary_sha256', {}).get(n) != hashes[n] for n in names[1:]):
    raise SystemExit('Server test hash mismatch; refusing to package.')
archives = [root/'samba-90457660.tar.gz']
archives.extend(root/'upstream-source'/n for n in ['gmp-6.3.0.tar.xz', 'gmp-6.3.0.tar.xz.sig', 'gnutls-3.8.14.tar.xz', 'gnutls-3.8.14.tar.xz.sig', 'libtasn1-4.21.0.tar.gz', 'nettle-4.0.tar.gz', 'nettle-4.0.tar.gz.sig', 'Parse-Yapp-1.21.tar.gz'])
pins = json.loads(Path(__file__).with_name('source-pins.json').read_text(encoding='utf-8'))
for archive in archives:
    if hashlib.sha256(archive.read_bytes()).hexdigest() != pins.get(archive.name):
        raise SystemExit(f'Source hash mismatch or unpinned release: {archive.name}')
manifest = {'samba_version': version, 'ndk': metadata['ndk'], 'ndk_revision': metadata['ndk_revision'], 'android_api': 28, 'abi': 'arm64-v8a',
            'build_profile': profile,
            'linkage': 'fully static; no PT_INTERP or DT_NEEDED', 'binary_sha256': hashes,
            'sources': {p.name: hashlib.sha256(p.read_bytes()).hexdigest() for p in archives}}
(out/'source-manifest.json').write_text(json.dumps(manifest, indent=2)+'\n', encoding='utf-8')
(out/'README.md').write_bytes((root/'tools/samba_android/SERVER-BUILD.md').read_bytes())
target = root / f'dist/samba-{version}-android-arm64-ndkr30-api28-{suffix}-build-kit.zip'
with zipfile.ZipFile(target, 'w', zipfile.ZIP_DEFLATED, compresslevel=6) as z:
    z.write(root/'build.ps1', 'build.ps1')
    z.write(root/'tools/samba_android/SERVER-BUILD.md', 'README.md')
    comparison = root / 'dist/smbclient-size-comparison.md'
    if comparison.is_file(): z.write(comparison, 'SIZE-COMPARISON.md')
    public_tools = ['SERVER-BUILD.md', 'adb-runner.sh', 'build-crypto.sh', 'build-samba.sh', 'clang-wrapper.sh', 'extract-source.py', 'hostcc-wrapper.sh', 'llvm-tool-wrapper.sh', 'package-server-release.py', 'package-static-smbclient.py', 'patch-samba.py', 'pkg-config-static.sh', 'prepare-static-crt.py', 'upstream-crypto-keys.asc', 'source-pins.json']
    public_tools += ['apply-patches.py','patch-manifest.json','patch-pipe-upload.py','patch-publisher.py','verify-rng-elf.py','prepare_compat_libc.py', 'arc4random_kernel.c']
    for name in public_tools:
        p = root / "tools/samba_android" / name
        if p.is_file():
            z.write(p, p.relative_to(root).as_posix())
    allowed = set(names) | {'source-version.txt', 'build-metadata.json', 'source-manifest.json',
                           'README.md', 'COPYING.txt', 'cross-answers.txt', 'SHA256SUMS.txt',
                           'elf-static-check.txt', 'functional-test-report.json',
                           'server-functional-test-report.json'}
    allowed.update(n + '-elf-static-check.txt' for n in names[1:])
    for p in sorted(out.iterdir()):
        if p.is_file() and p.name in allowed: z.write(p, p.relative_to(root).as_posix())
    size_out = root / 'dist/android-arm64-size'
    if size_out != out and (size_out / 'functional-test-report.json').is_file():
        size_report = json.loads((size_out / 'functional-test-report.json').read_text(encoding='utf-8'))
        if not size_report.get('success') or size_report.get('binary_sha256') != hashlib.sha256((size_out / 'smbclient').read_bytes()).hexdigest():
            raise SystemExit('Size-profile client test/hash mismatch; refusing to package.')
        # Only this additional client's exact bytes were validated above.
        for name in ('smbclient', 'functional-test-report.json'):
            p = size_out / name
            z.write(p, p.relative_to(root).as_posix())
    for p in archives:
        z.write(p, p.relative_to(root).as_posix())

with zipfile.ZipFile(target) as z:
    if z.testzip() is not None:
        raise SystemExit('Packaged ZIP integrity check failed.')
    for name in names:
        if hashlib.sha256(z.read((out/name).relative_to(root).as_posix())).hexdigest() != hashes[name]:
            raise SystemExit(f'Packaged binary hash mismatch: {name}')
target.with_suffix('.zip.sha256').write_text(hashlib.sha256(target.read_bytes()).hexdigest()+'  '+target.name+'\n')
print(target)
