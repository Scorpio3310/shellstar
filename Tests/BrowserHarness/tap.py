#!/usr/bin/python3 -I
"""Stands before a harness's program of the same name (run.sh, LIVE_TAP=1): passes everything on, and writes down what the app
and the program say to each other, each line with its time. One file for each start, in the folder TAP_LOGS or beside this."""
import json, os, subprocess, sys, threading, time

here = os.path.dirname(os.path.abspath(sys.argv[0])); name = os.path.basename(sys.argv[0])
rest = [p for p in os.environ.get('PATH', '').split(':') if p and os.path.abspath(p) != here]
real = next((os.path.join(p, name) for p in rest if os.access(os.path.join(p, name), os.X_OK)), None)
if not real: sys.exit(name + ' is not there')
if not any(w in ('acp', '--acp') for w in sys.argv[1:]): os.execv(real, [real] + sys.argv[1:])
words = [real] + sys.argv[1:] + (['--log-level', 'DEBUG'] if name == 'opencode' else [])
log = open(os.path.join(here, 'logs', f'{name}-{int(time.time())}-{os.getpid()}.jsonl'), 'a', buffering=1)
lock = threading.Lock()
heard, waits = [time.time()], set()
def note(mark, text):
    heard[0] = time.time()
    try: said = json.loads(text)
    except ValueError: said = {}
    if mark == '>' and said.get('method') and 'id' in said: waits.add(said['id'])
    if mark == '<' and not said.get('method'): waits.discard(said.get('id'))
    with lock: log.write(json.dumps([round(time.time(), 3), mark, text]) + '\n')
note('#', ' '.join(words))
note('#', json.dumps({k: v for k, v in os.environ.items() if k.startswith(('OPENCODE', 'BUN', 'XDG'))}))
child = subprocess.Popen(words, stdin=subprocess.PIPE, stdout=subprocess.PIPE)
def down():
    for line in sys.stdin.buffer:
        note('>', line.decode('utf-8', 'replace').rstrip('\n'))
        try: child.stdin.write(line); child.stdin.flush()
        except OSError: return
    note('#', 'the app closed its end')
    try: child.stdin.close()
    except OSError: pass
threading.Thread(target=down, daemon=True).start()
def watch():
    """Six seconds without a word while the app waits for an answer: what the program is doing then, beside the log."""
    looked = 0.0
    while child.poll() is None:
        time.sleep(1)
        if waits and time.time() - heard[0] > 6 and looked < heard[0]:
            looked = time.time() + 1; at = f'{log.name[:-6]}-still-{int(time.time())}'
            with lock: log.write(json.dumps([round(time.time(), 3), '#', 'still for 6 s']) + '\n')
            for tool, words in (('ps', ['/bin/bash', '-c', f'/bin/ps -o pid,ppid,stat,%cpu,time,etime,command -p {child.pid}; for p in $(/usr/bin/pgrep -P {child.pid}); do /bin/ps -o pid=,ppid=,stat=,%cpu=,time=,etime=,command= -p $p; done']), ('lsof', ['/usr/sbin/lsof', '-nP', '-p', str(child.pid)]),
                                ('sample', ['/usr/bin/sample', str(child.pid), '2', '-mayDie'])):
                try: said = subprocess.run(words, capture_output=True, timeout=30, text=True, errors='replace'); open(f'{at}.{tool}.txt', 'w').write(said.stdout + said.stderr)
                except Exception as e: note('#', f'{tool}: {e}')
threading.Thread(target=watch, daemon=True).start()
for line in child.stdout:
    note('<', line.decode('utf-8', 'replace').rstrip('\n'))
    sys.stdout.buffer.write(line); sys.stdout.buffer.flush()
code = child.wait(); note('#', f'ended with {code}'); os._exit(code if code >= 0 else 1)
