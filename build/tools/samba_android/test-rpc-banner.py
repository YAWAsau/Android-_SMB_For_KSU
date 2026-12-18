"""Check the real upstream RPC banner patch: exact scope, repeatability, drift guard."""
import ast
from pathlib import Path
import sys,tarfile,tempfile
from types import SimpleNamespace
script=Path(__file__).with_name('patch-samba.py')
tree=ast.parse(script.read_text(encoding='utf8'))
archive=Path(sys.argv[1])
paths=['source3/rpc_server/rpc_host.c','source3/rpc_server/rpc_worker_internal.c']
loops=[node for node in tree.body if isinstance(node,ast.For)
       and isinstance(node.iter,ast.Tuple)
       and all(isinstance(value,ast.Constant) for value in node.iter.elts)
       and [value.value for value in node.iter.elts]==paths]
assert len(loops)==1,'expected exactly one RPC banner patch loop'
code=compile(ast.Module(body=loops,type_ignores=[]),str(script),'exec')
with tempfile.TemporaryDirectory() as tmp,tarfile.open(archive,'r:gz') as tar:
    root=Path(tmp); original={}
    for name in paths:
        member=next(m for m in tar if m.name.endswith('/'+name))
        text=tar.extractfile(member).read().decode();original[name]=text
        p=root/name;p.parent.mkdir(parents=True,exist_ok=True);p.write_text(text,encoding='utf8')
    env={'Path':Path,'sys':SimpleNamespace(argv=['patch',tmp])}
    exec(code,env)
    for name in paths:
        updated=(root/name).read_text(encoding='utf8')
        start=original[name].index('\tDBG_STARTUP_NOTICE("%s version')
        end=original[name].index('samba_copyright_string());',start)+len('samba_copyright_string());')
        expected=original[name][:start]+'\t/* Android module: omit routine RPC startup banner; retain diagnostics. */'+original[name][end:]
        assert updated==expected,name
    exec(code,env)
    patched={name:(root/name).read_text(encoding='utf8') for name in paths}
    for drift in paths:
        for name in paths:(root/name).write_text(patched[name],encoding='utf8')
        (root/drift).write_text('anchor drift',encoding='utf8')
        try:exec(code,env)
        except SystemExit:pass
        else:raise AssertionError('upstream drift must fail: '+drift)
print('RPC patch: exact two-block replacement, idempotence and drift guard PASS')
