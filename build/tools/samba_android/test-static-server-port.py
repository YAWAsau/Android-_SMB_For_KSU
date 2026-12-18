"""Host-only regression; requires the same Impacket dependency as the I/O test."""
import json
from pathlib import Path
import socket
import subprocess
import sys
import tempfile
import time

def stop_servers(processes):
    # A slow server must not prevent the other test servers from being reaped.
    for proc in processes:
        if proc.poll() is not None:
            if proc.stderr is not None:
                proc.stderr.close()
            continue
        proc.terminate()
        try:
            proc.communicate(timeout=10)
        except subprocess.TimeoutExpired:
            proc.kill()
            proc.communicate()

script = Path(__file__).with_name('test-static-smbclient.py')
missing = subprocess.run([sys.executable, str(script)], capture_output=True, text=True)
assert missing.returncode == 2 and '--serial is required' in missing.stderr
with tempfile.TemporaryDirectory() as tmp:
    processes = []
    try:
        ports = []
        for number in range(3):
            state = Path(tmp) / str(number)
            (state / 'share').mkdir(parents=True)
            (state / 'server.json').write_text(json.dumps(dict(username='fixture', password='fixture-only')))
            proc = subprocess.Popen([sys.executable, str(script), '--server', str(state)],
                                    stdout=subprocess.DEVNULL, stderr=subprocess.PIPE)
            processes.append(proc)
            deadline = time.monotonic() + 20
            while not (state / 'server-port.txt').exists():
                assert proc.poll() is None, proc.communicate()[1].decode(errors='replace')
                assert time.monotonic() < deadline, 'server port publication timed out'
                time.sleep(.05)
            port = int((state / 'server-port.txt').read_text())
            with socket.create_connection(('127.0.0.1', port), timeout=2):
                pass
            ports.append(port)
        assert len(set(ports)) == len(ports)
    finally:
        stop_servers(processes)
print('PASS: missing device rejected; concurrent servers own distinct published ports')
