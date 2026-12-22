import os, pty, sys, time, select, signal, json, glob, struct, fcntl, termios, re
R, P = sys.argv[1:3]; tools = sys.argv[3:]
H = R + '/home'
def words(tool, m):
    if tool == 'pi' and m.startswith('@'): m = ' ' + m
    return {'claude': ['--', m], 'codex': ['--', m], 'pi': ['--', m], 'vibe': ['--', m], 'omp': ['--', m], 'opencode': ['--prompt=' + m],
            'copilot': ['--interactive=' + m], 'hermes': ['--query=' + m], 'openclaw': ['--message=' + m],
            'qwen': ['--prompt-interactive=' + m], 'goose': ['run', '--with-builtin', 'developer', '--interactive', '--text=' + m]}[tool]
MESSAGES = {'plain': 'Say hello MARK', 'dash and lines': '--Fix "it" MARK\nsecond line \u010d $HOME `x`', 'file first': '@README.md explain MARK', 'slash inside': 'Look at src/a.ts MARK / then stop'}
def texts(v):
    if isinstance(v, str): yield v
    elif isinstance(v, dict):
        for x in v.values(): yield from texts(x)
    elif isinstance(v, list):
        for x in v: yield from texts(x)
def run(tool, name, m, limit=90):
    mark = 'MARK%d' % int(time.time() * 1000 % 1e8); m = m.replace('MARK', mark)
    before = set(glob.glob(R + '/bodies/*'))
    env = {'HOME': H, 'CFFIXED_USER_HOME': H, 'USER': os.environ['USER'], 'LOGNAME': os.environ['USER'], 'TMPDIR': os.environ.get('TMPDIR', '/tmp'), 'SHELL': '/bin/zsh', 'LANG': 'en_US.UTF-8',
           'TERM': 'xterm-256color', 'PATH': P, 'SHELLSTAR_CONFIG_DIR': H + '/.config/shellstar'}
    args = [R + '/Shellstar.app/Contents/MacOS/Launcher', '--run', 'endpoint', 'launch', tool, '--model', 'demo-model', '--'] + words(tool, m)
    if os.environ.get('VIA') == 'omlx': args = ['/Applications/oMLX.app/Contents/MacOS/omlx-cli', 'launch', tool, '--model', 'demo-model', '--'] + words(tool, m)
    pid, fd = pty.fork()
    if pid == 0:
        os.chdir(R + '/project'); os.execve(args[0], args, env)
    fcntl.ioctl(fd, termios.TIOCSWINSZ, struct.pack('HHHH', 40, 120, 0, 0))
    out = b''; began = time.time(); seen = None; whole = False; ended = None; asked = 0; quiet = began
    while time.time() - began < limit:
        r, _, _ = select.select([fd], [], [], .3)
        if r:
            try: d = os.read(fd, 65536)
            except OSError: ended = 'ended'; break
            if not d: ended = 'ended'; break
            out += d; quiet = time.time()
            # What a terminal answers.
            if b'\x1b[6n' in d: os.write(fd, b'\x1b[1;1R')
            if b'\x1b[c' in d: os.write(fd, b'\x1b[?62;22c')
            if b'\x1b]11;?' in d: os.write(fd, b'\x1b]11;rgb:ffff/ffff/ffff\x07')
        if seen is None and asked < 4 and time.time() - quiet > 2.5 and re.search(rb'(?i)trust|press enter|continue|get started|skip', out[-6000:]): os.write(fd, b'\r'); asked += 1; quiet = time.time()
        # A harness may ask for the chat's title first, with the words set otherwise: any request that has them whole will do.
        if seen is None or not whole:
            for f in set(glob.glob(R + '/bodies/*')) - before:
                try: body = json.load(open(f))
                except Exception: continue
                for t in texts(body):
                    if mark in t: seen = seen or time.time() - began; whole = whole or m in t; got = t
        if seen and time.time() - began > seen + 6: break
    w = os.waitpid(pid, os.WNOHANG); alive = w[0] == 0 and not ended
    screen = re.sub(rb'\x1b(\[[0-9;?<>=:]*[ -/]*[@-~]|\][^\x07\x1b]*(\x07|\x1b\\)|[PX^_].*?\x1b\\|.)', b' ', out).decode('utf8', 'replace')
    print('%-9s %-15s %s, %s, %s' % (tool, name, 'sent after %.0f s' % seen if seen else 'NOT SENT', 'word for word' if whole else 'changed', 'stays open' if alive else 'ENDED %s' % (w[1],)) + (', after %d Return' % asked if asked else ''), flush=True)
    if not (seen and whole and alive): print('   ', repr(re.sub(r'\s+', ' ', screen)[-420:]), *(['\n    got', repr(got[:200])] if seen and not whole else []), flush=True)
    if alive:
        for one in (signal.SIGHUP, signal.SIGKILL):
            for stop in (os.killpg, os.kill):
                try: stop(pid, one)
                except (ProcessLookupError, PermissionError): pass
            time.sleep(.5)
    os.close(fd)
    try: os.waitpid(pid, 0)
    except ChildProcessError: pass
for tool in tools:
    for name, m in MESSAGES.items(): run(tool, name, m)
