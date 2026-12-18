"""Exercise actual patch sections without building or changing upstream sources."""
import ast
import os
from pathlib import Path
import tempfile
from types import SimpleNamespace

script = Path(__file__).with_name('patch-samba.py')
tree = ast.parse(script.read_text(encoding='utf8'))
helper = next(n for n in tree.body if isinstance(n, ast.FunctionDef) and n.name == 'replace_required')

def section(first, last):
    start = next(i for i, n in enumerate(tree.body) if isinstance(n, ast.Assign)
                 and any(isinstance(t, ast.Name) and t.id == first for t in n.targets))
    end = next(i for i in range(start, len(tree.body))
               if isinstance(tree.body[i], ast.Expr)
               and isinstance(tree.body[i].value, ast.Call)
               and isinstance(tree.body[i].value.func, ast.Attribute)
               and isinstance(tree.body[i].value.func.value, ast.Name)
               and tree.body[i].value.func.value.id == last
               and tree.body[i].value.func.attr == 'write_text')
    return compile(ast.Module(body=[helper] + tree.body[start:end+1], type_ignores=[]), str(script), 'exec')

with tempfile.TemporaryDirectory() as tmp:
    root = Path(tmp)
    cases = [
        ('dumpcore', 'source3/lib/dumpcore.c', 'umask(~(0700));', 'umask(0077);'),
        ('passwd_source', 'lib/util/util_pw.c',
         '\n'.join(f'strlen(from->{f}); talloc_strdup(ret, from->{f});' for f in ('pw_passwd', 'pw_gecos')),
         'from->pw_passwd : "*"'),
    ]
    for name, relative, original, expected in cases:
        code = section(name, name)
        target = root / relative
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_text(original)
        env = dict(Path=Path, sys=SimpleNamespace(argv=['patch', tmp]))
        exec(code, env)
        patched = target.read_text()
        assert expected in patched
        exec(code, env)
        assert target.read_text() == patched, 'patch must be idempotent'
        target.write_text('upstream anchor changed')
        try:
            exec(code, env)
        except SystemExit:
            pass
        else:
            raise AssertionError('missing patch anchor must fail the build')
        assert target.read_text() == 'upstream anchor changed'
print('PASS: dumpcore and passwd guards apply, remain idempotent, and reject changed anchors')

def assignment(name, after=0):
    return next(i for i in range(after, len(tree.body)) if isinstance(tree.body[i], ast.Assign)
                and any(isinstance(t, ast.Name) and t.id == name for t in tree.body[i].targets))

with tempfile.TemporaryDirectory() as tmp:
    root = Path(tmp)
    begin, end = assignment('getauxval_source'), assignment('gccdeps')
    code = compile(ast.Module(body=tree.body[begin:end], type_ignores=[]), str(script), 'exec')
    targets = [root / 'third_party/heimdal/lib/roken/getauxval.c', root / 'lib/replace/replace.c']
    for target, macro in zip(targets, ['HAVE_GETAUXVAL', 'HAVE_LINUX_IOCTL']):
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_text(f'#ifdef {macro}\n')
    env = dict(Path=Path, sys=SimpleNamespace(argv=['patch', tmp]))
    exec(code, env)
    for target in targets:
        assert '_SAMBA_HOSTCC_' in target.read_text()
        os.utime(target, ns=(1_000_000_000, 1_000_000_000))
    before = [p.stat().st_mtime_ns for p in targets]
    exec(code, env)
    assert [p.stat().st_mtime_ns for p in targets] == before

    begin = assignment('static_anchor') - 1
    assert begin >= 0, 'static_anchor must follow its source-text assignment'
    end = assignment('replace_text', begin)
    code = compile(ast.Module(body=tree.body[begin:end], type_ignores=[]), str(script), 'exec')
    target = root / 'wafsamba.py'
    anchor = '    # first create a target for building the object files for this binary\n'
    target.write_text('def fixture(binname, pie_ldflags):\n' + anchor + '    pass\n')
    env = dict(wafsamba=target)
    exec(code, env)
    patched = target.read_text()
    assert patched != 'def fixture(binname, pie_ldflags):\n' + anchor + '    pass\n', 'linker patch did not run'
    compile(patched, 'fixture', 'exec')
    os.utime(target, ns=(1_000_000_000, 1_000_000_000))
    before = target.stat().st_mtime_ns
    exec(code, env)
    assert target.read_text() == patched and target.stat().st_mtime_ns == before
    partial = patched.replace("        pie_ldflags = [flag for flag in pie_ldflags if flag != '-pie']\n", '')
    target.write_text(partial)
    try:
        exec(code, env)
    except SystemExit as error:
        assert 'Incomplete existing' in str(error)
    else:
        raise AssertionError('partial linker patch silently duplicated')
    assert target.read_text() == partial
print('PASS: unchanged source mtimes preserved; partial linker patch rejected without duplicate block')

with tempfile.TemporaryDirectory() as tmp:
    root = Path(tmp)
    (root / 'source3/rpc_server').mkdir(parents=True)
    server = root / 'source3/wscript_build'
    server.write_text("bld.SAMBA3_LIBRARY('smbd_base',\n                        RPC_NCACN_NP\n)\nbld.SAMBA3_LIBRARY('unrelated',\n                        RPC_NCACN_NP\n)\n")
    rpc = root / 'source3/rpc_server/wscript_build'
    rpc.write_text("bld.SAMBA3_SUBSYSTEM('RPC_NCACN_NP',\n                    source='rpc_ncacn_np.c rpc_handles.c',\n                    deps='auth common_auth npa_tstream')")
    begin, end = assignment('server_build'), assignment('dynconfig')
    code = compile(ast.Module(body=tree.body[begin:end], type_ignores=[]), str(script), 'exec')
    exec(code, dict(Path=Path, sys=SimpleNamespace(argv=['patch', tmp])))
    text = server.read_text()
    assert 'RPC_NCACN_NP_TRANSPORT' in text.split("'unrelated'")[0]
    assert 'RPC_NCACN_NP_TRANSPORT' not in text.split("'unrelated'")[1]
    server.write_text("bld.SAMBA3_LIBRARY('renamed', source='x.c')\n")
    try:
        exec(code, dict(Path=Path, sys=SimpleNamespace(argv=['patch', tmp])))
    except SystemExit as error:
        assert 'Missing smbd_base library anchor' in str(error)
    else:
        raise AssertionError('missing smbd_base anchor accepted')
print('PASS legacy RPC dependency rewrite only affects smbd_base')
