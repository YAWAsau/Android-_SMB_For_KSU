"""Build private r30 static runtime; never edit the installed NDK."""
from pathlib import Path
import argparse, hashlib, json, struct, subprocess, sys, tempfile
p=argparse.ArgumentParser()
p.add_argument('--ndk',type=Path,required=True)
p.add_argument('--out',type=Path,required=True)
a=p.parse_args()
tools=Path(__file__).resolve().parents[1]/'build/tools/samba_android'
sys.path.insert(0,str(tools))
from prepare_compat_libc import prepare
metadata=prepare(a.ndk,a.out)
tc=a.ndk/'toolchains/llvm/prebuilt/windows-x86_64'
lib=tc/'sysroot/usr/lib/aarch64-linux-android'
# r30 libc contains Android's Rust std personality. Give all its archive-local
# definitions/references a private name so it cannot collide with our Rust std.
archive=a.out/'libc.a'
symbols=subprocess.check_output([str(tc/'bin/llvm-nm.exe'),'--defined-only',str(archive)],text=True)
if sum(line.split()[-1:] == ['rust_eh_personality'] for line in symbols.splitlines()) != 1:
 raise SystemExit('Expected exactly one Bionic Rust personality definition')
subprocess.run([str(tc/'bin/llvm-objcopy.exe'),'--redefine-sym','rust_eh_personality=__smbctl_bionic_rust_eh_personality',str(archive)],check=True)
subprocess.run([str(tc/'bin/llvm-ranlib.exe'),str(archive)],check=True)
metadata['bionic_personality_namespace']='__smbctl_bionic_rust_eh_personality'
metadata['private_libc_sha256']=hashlib.sha256(archive.read_bytes()).hexdigest()
with tempfile.TemporaryDirectory(dir=a.out) as t:
 t=Path(t);note=t/'android.note'
 subprocess.run([str(tc/'bin/llvm-objcopy.exe'),'--dump-section',f'.note.android.ident={note}',str(lib/'28/crtbegin_dynamic.o'),str(t/'copy.o')],check=True)
 expected=struct.pack('<III',8,132,1)+b'Android\0'+struct.pack('<I',28)+b'r30'.ljust(64,b'\0')+b'16248370'.ljust(64,b'\0')
 if note.read_bytes()!=expected:raise SystemExit('Unexpected official API28/r30 CRT note')
 subprocess.run([str(tc/'bin/llvm-objcopy.exe'),'--update-section',f'.note.android.ident={note}',str(lib/'crtbegin_static.o'),str(a.out/'crtbegin_static.o')],check=True)
metadata['crt_sha256']=hashlib.sha256((a.out/'crtbegin_static.o').read_bytes()).hexdigest()
(a.out/'runtime-compat.json').write_text(json.dumps(metadata,indent=2)+'\n')
