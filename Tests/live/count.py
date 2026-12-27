#!/usr/bin/env python3
# Counts what a request's parts take with a real tokenizer, for Tests/live's canned servers: count.py PORT tokenizer.json LOG
import json,sys
from http.server import BaseHTTPRequestHandler,ThreadingHTTPServer
from tokenizers import Tokenizer
tok=Tokenizer.from_file(sys.argv[2]); log=open(sys.argv[3],'a')
n=lambda s: len(tok.encode(s,add_special_tokens=False).ids) if s else 0
def text(v):
    if v is None: return ''
    if isinstance(v,str): return v
    if isinstance(v,list): return '\n'.join(text(x) for x in v)
    if isinstance(v,dict): return text(v.get('text') if 'text' in v else v.get('content') if 'content' in v else v.get('output'))
    return str(v)
def mine(t): 
    t=t.lstrip(); return not(t.startswith('<') or t.startswith('# AGENTS.md'))
def parts(b):
    p=dict(system='',tools='',added='',user='',assistant='',calls='',results='')
    def user(v):
        for x in (v if isinstance(v,list) else [v]):
            t=text(x); p['user' if mine(t) else 'added']+=t
    p['system']+=text(b.get('system'))+text(b.get('instructions'))
    if b.get('tools'): p['tools']+=json.dumps(b['tools'],ensure_ascii=False)
    for m in (b.get('messages') or []):
        r=m.get('role'); c=m.get('content')
        if r in('system','developer'): p['system']+=text(c)
        elif r=='tool': p['results']+=text(c)
        elif r=='assistant':
            for x in (c if isinstance(c,list) else [c]):
                if isinstance(x,dict) and x.get('type')=='tool_use': p['calls']+=x['name']+json.dumps(x['input'],ensure_ascii=False)
                else: p['assistant']+=text(x)
            for t in m.get('tool_calls') or []: p['calls']+=t['function']['name']+t['function']['arguments']
        elif r=='user':
            for x in (c if isinstance(c,list) else [c]):
                if isinstance(x,dict) and x.get('type')=='tool_result': p['results']+=text(x.get('content'))
                else: user(x)
    i=b.get('input')
    for m in (i if isinstance(i,list) else []):
        t=m.get('type')
        if t=='additional_tools': p['tools']+=json.dumps({k:v for k,v in m.items() if k not in('type','role')},ensure_ascii=False)
        elif t in('function_call','custom_tool_call'): p['calls']+=m.get('name','')+(m.get('arguments') or m.get('input') or '')
        elif t in('function_call_output','custom_tool_call_output'): p['results']+=text(m.get('output'))
        elif t=='message' or m.get('role'):
            if m.get('role') in('developer','system'): p['system']+=text(m.get('content'))
            elif m.get('role')=='assistant': p['assistant']+=text(m.get('content'))
            else: user(m.get('content'))
    return p
class H(BaseHTTPRequestHandler):
    def do_POST(self):
        b=json.loads(self.rfile.read(int(self.headers['content-length'])))
        c={k:n(v) for k,v in parts(b).items()}; c['total']=sum(c.values())
        if self.path!='/quiet': print(json.dumps(c),file=log,flush=True)
        o=json.dumps(c).encode(); self.send_response(200); self.send_header('content-length',str(len(o))); self.end_headers(); self.wfile.write(o)
    def log_message(self,*a): pass
ThreadingHTTPServer(('127.0.0.1',int(sys.argv[1])),H).serve_forever()
