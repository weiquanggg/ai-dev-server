#!/usr/bin/env python3
"""ai-dev-server Web Control Plane — V1.9 with Auth, Audit, Statistics."""

import json, os, re, hashlib, subprocess, time, glob, uuid
from pathlib import Path
from datetime import datetime, timedelta
from functools import wraps

import uvicorn
from fastapi import FastAPI, WebSocket, Request, HTTPException, Depends
from fastapi.responses import HTMLResponse, JSONResponse, RedirectResponse
from fastapi.staticfiles import StaticFiles

PROJECT_ROOT = os.environ.get("PROJECT_ROOT", "/opt/ai-dev-server")
SCRIPTS = os.path.join(PROJECT_ROOT, "scripts")
CONFIG  = os.path.join(PROJECT_ROOT, "config")
WEB_DIR = os.path.join(PROJECT_ROOT, "web")
RUNTIME = os.path.join(PROJECT_ROOT, "runtime")
AUDIT_DIR = os.path.join(RUNTIME, "audit")
STATS_DIR = os.path.join(RUNTIME, "statistics")

os.makedirs(AUDIT_DIR, exist_ok=True)
os.makedirs(STATS_DIR, exist_ok=True)

app = FastAPI(title="ai-dev-server Control Plane", version="1.9.0")

# ── Session store (in-memory) ──────────────────────────────────────────────
SESSION_STORE = {}

def create_session(username: str, role: str) -> str:
    sid = uuid.uuid4().hex
    SESSION_STORE[sid] = {"username": username, "role": role, "created": datetime.now()}
    return sid

def get_session(sid: str) -> dict:
    s = SESSION_STORE.get(sid)
    if not s: return None
    if datetime.now() - s["created"] > timedelta(hours=8):
        del SESSION_STORE[sid]; return None
    return s

# ── Audit logger ───────────────────────────────────────────────────────────
def audit(action: str, user: str = "anonymous", detail: str = ""):
    entry = {"ts": datetime.now().isoformat(), "action": action, "user": user, "detail": detail}
    with open(os.path.join(AUDIT_DIR, "audit.jsonl"), "a") as f:
        f.write(json.dumps(entry) + "\n")
    # stats counter
    stats_file = os.path.join(STATS_DIR, "actions.json")
    try:
        d = json.load(open(stats_file)) if os.path.isfile(stats_file) else {}
    except: d = {}
    d[action] = d.get(action, 0) + 1
    with open(stats_file, "w") as f: json.dump(d, f)

# ── Permission check ───────────────────────────────────────────────────────
def load_auth():
    with open(os.path.join(CONFIG, "auth.yaml")) as f:
        return f.read()

def check_perm(session: dict, perm: str) -> bool:
    if not session: return False
    role_perms = {"admin": ["*"], "developer": ["server:start","server:stop","server:restart",
        "model:switch","model:download","logs:read","config:read","mcp:start","mcp:stop"],
        "viewer": ["logs:read","config:read"]}
    allowed = role_perms.get(session.get("role",""), [])
    return "*" in allowed or perm in allowed

def require_perm(perm: str):
    def decorator(fn):
        @wraps(fn)
        async def wrapper(request: Request, *a, **kw):
            sid = request.cookies.get("session_id", "")
            s = get_session(sid)
            if not s or not check_perm(s, perm):
                raise HTTPException(403, "Forbidden")
            return await fn(request, *a, **kw)
        return wrapper
    return decorator

# ── Helpers ────────────────────────────────────────────────────────────────
def run_script(name: str, args: str = "") -> dict:
    script = os.path.join(SCRIPTS, name)
    if not os.path.isfile(script): return {"ok": False, "error": f"Script not found: {script}"}
    try:
        r = subprocess.run(["bash", script] + (args.split() if args else []),
                           capture_output=True, text=True, timeout=120, cwd=PROJECT_ROOT)
        return {"ok": r.returncode == 0, "exit_code": r.returncode,
                "stdout": r.stdout[-4000:], "stderr": r.stderr[-2000:]}
    except subprocess.TimeoutExpired:
        return {"ok": False, "error": "timeout"}

def gpu_metrics():
    try:
        r = subprocess.run(["nvidia-smi","--query-gpu=name,memory.used,memory.total,utilization.gpu,temperature.gpu,power.draw",
            "--format=csv,noheader,nounits"], capture_output=True, text=True, timeout=5)
        p = [x.strip() for x in r.stdout.strip().split(",")]
        return {"name":p[0] if len(p)>0 else "N/A","vram_used_mb":int(p[1]) if len(p)>1 else 0,
                "vram_total_mb":int(p[2]) if len(p)>2 else 0,"util_pct":int(p[3]) if len(p)>3 else 0,
                "temp_c":int(p[4]) if len(p)>4 else 0,"power_w":float(p[5]) if len(p)>5 else 0}
    except: return {}

def server_status():
    pf = os.path.join(PROJECT_ROOT,"runtime/llama.pid")
    st,pid,up = "stopped",None,"N/A"
    if os.path.isfile(pf):
        try:
            pid=int(open(pf).read().strip()); os.kill(pid,0); st="running"
            r=subprocess.run(["ps","-o","etimes=","-p",str(pid)],capture_output=True,text=True,timeout=3)
            s=int(r.stdout.strip()or 0); d,h=s//86400,(s%86400)//3600
            m=(s%3600)//60; sc=s%60
            parts=[];
            if d: parts.append(f"{d}d")
            if h: parts.append(f"{h}h")
            if m: parts.append(f"{m}m")
            parts.append(f"{sc}s"); up=" ".join(parts)
        except: st="stale_pid"
    return {"status":st,"pid":pid,"uptime":up}

def current_model():
    cf=os.path.join(PROJECT_ROOT,"runtime/current-model")
    return open(cf).read().strip() if os.path.isfile(cf) else ""

def models_info():
    models=[]
    yf=os.path.join(CONFIG,"models.yaml")
    if not os.path.isfile(yf): return models
    cur=current_model()
    nm=fl=ctx=desc=""
    with open(yf) as f:
        for line in f:
            line=line.rstrip()
            if not line or line.lstrip().startswith("#"): continue
            if line.startswith("models:"): continue
            m=re.match(r'^  (\S+):$',line)
            if m:
                if nm: models.append({"name":nm,"file":fl,"context":ctx,"description":desc,"current":nm==cur})
                nm,fl,ctx,desc=m.group(1),"","",""
            elif "file:" in line: fl=line.split('"')[1] if '"' in line else line.split(":",1)[1].strip()
            elif "context:" in line: ctx=line.split(":",1)[1].strip()
            elif "description:" in line: desc=line.split('"')[1] if '"' in line else line.split(":",1)[1].strip()
        if nm: models.append({"name":nm,"file":fl,"context":ctx,"description":desc,"current":nm==cur})
    return models

def get_auth_users():
    users = []
    with open(os.path.join(CONFIG,"auth.yaml")) as f:
        for line in f:
            m = re.match(r'^\s*- username:\s*(\S+)', line)
            if m: users.append(m.group(1))
    return users

def get_api_keys():
    keys = []
    yf = os.path.join(CONFIG,"api-keys.yaml")
    if not os.path.isfile(yf): return keys
    cur_name = ""
    with open(yf) as f:
        for line in f:
            m = re.match(r'^  (\S+):$', line)
            if m: cur_name = m.group(1)
            elif "key:" in line and cur_name:
                k = line.split('"')[1] if '"' in line else line.split(":",1)[1].strip()
                keys.append({"client": cur_name, "key_preview": k[:12]+"..."+k[-4:] if len(k)>16 else k})
                cur_name = ""
    return keys

def get_audit_logs(lines=50):
    fpath = os.path.join(AUDIT_DIR,"audit.jsonl")
    if not os.path.isfile(fpath): return []
    with open(fpath) as f:
        all_lines = f.readlines()
        return [json.loads(l) for l in all_lines[-lines:]]

def get_statistics():
    sf = os.path.join(STATS_DIR,"actions.json")
    if not os.path.isfile(sf): return {"actions":{}, "total_requests":0, "total_users":0}
    d = json.load(open(sf))
    return {"actions": d, "total_requests": sum(d.values()), "total_users": len(SESSION_STORE)}

# ── Auth pages ─────────────────────────────────────────────────────────────
@app.get("/login", response_class=HTMLResponse)
def page_login():
    return HTMLResponse("""<!DOCTYPE html><html lang="zh"><head><meta charset="UTF-8"><title>Login | ai-dev-server</title>
<style>:root{--bg:#0f172a;--panel:#1e293b;--text:#e2e8f0;--accent:#8b5cf6;--red:#ef4444}
*{box-sizing:border-box;margin:0;padding:0}body{background:var(--bg);color:var(--text);font-family:system-ui,sans-serif;display:flex;justify-content:center;align-items:center;min-height:100vh}
.login-box{background:var(--panel);border:1px solid #334155;border-radius:12px;padding:2rem;width:360px}
.login-box h1{color:var(--accent);text-align:center;margin-bottom:1.5rem;font-size:1.3rem}
.input-group{margin-bottom:1rem}input{width:100%;padding:.6rem;border:1px solid #334155;border-radius:6px;background:#0f172a;color:var(--text);font-size:.9rem}
.btn{width:100%;padding:.6rem;border-radius:6px;border:none;background:var(--accent);color:#fff;font-size:.9rem;cursor:pointer;font-weight:600}
.btn:hover{opacity:.9}.error{color:var(--red);text-align:center;margin-top:.5rem;font-size:.85rem}
</style></head><body><div class="login-box">
<h1>🔐 ai-dev-server</h1>
<form method="POST" action="/login">
<div class="input-group"><input type="text" name="username" placeholder="Username" required></div>
<div class="input-group"><input type="password" name="password" placeholder="Password" required></div>
<button type="submit" class="btn">Sign In</button>
<div id="error" class="error"></div>
</form></div></body></html>""")

@app.post("/login")
async def do_login(request: Request):
    form = await request.form()
    username = form.get("username","")
    password = form.get("password","")
    pw_hash = hashlib.sha256(password.encode()).hexdigest()
    # parse auth.yaml for user validation
    valid = False; role = ""
    with open(os.path.join(CONFIG,"auth.yaml")) as f:
        content = f.read()
    for line in content.split("\n"):
        line = line.strip()
    # simple approach: search for username and verify hash
    lines = content.split("\n")
    for i, line in enumerate(lines):
        lm = re.match(r'^\s*- username:\s*(\S+)', line)
        if lm and lm.group(1) == username:
            for j in range(i, min(i+5, len(lines))):
                hm = re.match(r'^\s*password_hash:\s*"sha256:(\S+)"', lines[j])
                if hm and hm.group(1) == pw_hash:
                    valid = True
                rm = re.match(r'^\s*role:\s*(\S+)', lines[j])
                if rm: role = rm.group(1)
    if not valid:
        return HTMLResponse("""<script>document.getElementById('error').textContent='Invalid credentials';history.back()</script>""", status_code=401)
    sid = create_session(username, role)
    audit("login", username, f"role={role}")
    resp = RedirectResponse("/", status_code=303)
    resp.set_cookie("session_id", sid, httponly=True, max_age=28800)
    return resp

@app.get("/logout")
def do_logout(request: Request):
    sid = request.cookies.get("session_id","")
    s = get_session(sid)
    if s: audit("logout", s["username"])
    SESSION_STORE.pop(sid, None)
    resp = RedirectResponse("/login", status_code=303)
    resp.delete_cookie("session_id")
    return resp

def get_current_user(request: Request):
    sid = request.cookies.get("session_id","")
    s = get_session(sid)
    if s: return s
    if request.url.path.startswith("/api/"): raise HTTPException(401,"Unauthorized")
    return None

# ── REST API ───────────────────────────────────────────────────────────────
@app.get("/api/status")
def api_status(request: Request):
    u = get_current_user(request)
    srv = server_status()
    return {
        "version":"1.9.0","timestamp":datetime.now().isoformat(),
        "server":srv,"gpu":gpu_metrics(),"current_model":current_model(),
        "models":models_info(),
        "port_8080":subprocess.run(["ss","-tlnp"],capture_output=True,text=True).stdout.count(":8080")>0,
        "port_4000":subprocess.run(["ss","-tlnp"],capture_output=True,text=True).stdout.count(":4000")>0,
        "user": u["username"] if u else None, "role": u["role"] if u else None,
    }

@app.get("/api/models")
def api_models(request: Request):
    get_current_user(request)
    return {"models":models_info(),"current":current_model()}

@app.post("/api/model/switch")
async def api_model_switch(request: Request):
    u = get_current_user(request)
    if not check_perm(u, "model:switch"): raise HTTPException(403,"Forbidden")
    data = await request.json()
    name = data.get("name","")
    if not name: return JSONResponse({"ok":False,"error":"model name required"},400)
    result = run_script("switch-model.sh", name)
    audit("model:switch", u["username"], f"model={name}")
    return result

@app.post("/api/service/start")
async def api_service_start(request: Request):
    u = get_current_user(request)
    if not check_perm(u, "server:start"): raise HTTPException(403,"Forbidden")
    data = await request.json()
    svc = data.get("service","")
    mapping = {"llama":"start.sh","litellm":"gateway-start.sh","mcp":"mcp-start.sh"}
    if svc not in mapping: return JSONResponse({"ok":False,"error":f"unknown:{svc}"},400)
    audit("server:start", u["username"], f"service={svc}")
    return run_script(mapping[svc])

@app.post("/api/service/stop")
async def api_service_stop(request: Request):
    u = get_current_user(request)
    if not check_perm(u, "server:stop"): raise HTTPException(403,"Forbidden")
    data = await request.json()
    svc = data.get("service","")
    mapping = {"llama":"stop.sh --force","litellm":"gateway-stop.sh --force","mcp":"mcp-stop.sh"}
    if svc not in mapping: return JSONResponse({"ok":False,"error":f"unknown:{svc}"},400)
    audit("server:stop", u["username"], f"service={svc}")
    return run_script(*mapping[svc].split(" ",1))

@app.get("/api/logs/{name}")
def api_logs(name: str, lines: int = 50, request: Request = None):
    get_current_user(request)
    log_map = {"server":"logs/server.log","litellm":"logs/litellm.log","requests":"runtime/logs/requests.jsonl","web":"logs/web.log"}
    if name not in log_map: return JSONResponse({"ok":False,"error":f"unknown log:{name}"},400)
    path = os.path.join(PROJECT_ROOT, log_map[name])
    if not os.path.isfile(path): return {"lines":[],"message":"log file not found"}
    with open(path) as f: content = f.readlines()
    return {"lines":[l.rstrip() for l in content[-lines:]],"total":len(content)}

@app.get("/api/security/audit")
def api_audit(request: Request, lines: int = 100):
    u = get_current_user(request)
    if not check_perm(u, "audit:read"): raise HTTPException(403,"Forbidden")
    return {"logs": get_audit_logs(lines)}

@app.get("/api/security/statistics")
def api_statistics(request: Request):
    get_current_user(request)
    return get_statistics()

@app.get("/api/security/users")
def api_users(request: Request):
    u = get_current_user(request)
    if not check_perm(u, "users:manage"): raise HTTPException(403,"Forbidden")
    return {"users": get_auth_users()}

@app.get("/api/security/apikeys")
def api_apikeys(request: Request):
    get_current_user(request)
    return {"api_keys": get_api_keys()}

# ── Pages ──────────────────────────────────────────────────────────────────
PAGE_STYLE = """<style>:root{--bg:#0f172a;--panel:#1e293b;--border:#334155;--text:#e2e8f0;--dim:#94a3b8;--green:#22c55e;--yellow:#eab308;--red:#ef4444;--accent:#8b5cf6}
*{box-sizing:border-box;margin:0;padding:0}body{background:var(--bg);color:var(--text);font-family:system-ui,sans-serif;display:flex;min-height:100vh}
nav{width:200px;background:var(--panel);border-right:1px solid var(--border);padding:1rem;position:fixed;top:0;left:0;bottom:0}
nav h2{color:var(--accent);font-size:1rem;margin-bottom:1rem}nav a{color:var(--dim);text-decoration:none;display:block;padding:.5rem;border-radius:6px;font-size:.9rem}
nav a:hover,nav a.active{background:var(--border);color:var(--text)}
main{margin-left:200px;flex:1;padding:1.5rem}.card{background:var(--panel);border:1px solid var(--border);border-radius:8px;padding:1rem;margin-bottom:1rem}
.grid{display:grid;grid-template-columns:repeat(auto-fit,minmax(280px,1fr));gap:1rem}
.metric-row{display:flex;justify-content:space-between;padding:.25rem 0;font-size:.85rem}.metric-row span:first-child{color:var(--dim)}
.btn{padding:.4rem .8rem;border-radius:6px;border:1px solid var(--border);background:var(--panel);color:var(--text);cursor:pointer;font-size:.8rem}
.btn:hover{background:var(--border)}.btn-primary{background:var(--accent);border-color:var(--accent)}
table{width:100%;border-collapse:collapse}th,td{padding:.5rem;text-align:left;border-bottom:1px solid var(--border)}th{color:var(--dim)}
</style>"""

NAV_HTML = """<nav><h2>⚡ ai-dev-server</h2>
<a href="/">Dashboard</a><a href="/models">Models</a><a href="/agents">Agents</a><a href="/logs">Logs</a>
<a href="/security">Security</a><a href="/settings">Settings</a>
<div style="margin-top:auto;padding-top:1rem;border-top:1px solid var(--border)">
<a href="/logout">🚪 Logout</a></div></nav>"""

@app.get("/", response_class=HTMLResponse)
def page_index(request: Request):
    u = get_current_user(request)
    if not u: return RedirectResponse("/login")
    return HTMLResponse(f"""<!DOCTYPE html><html lang="zh"><head><meta charset="UTF-8"><title>Dashboard | ai-dev-server</title>{PAGE_STYLE}</head><body>
{NAV_HTML}<main><h1>Dashboard</h1><p style="color:var(--dim);margin-bottom:1rem">Logged in as: <b>{u['username']}</b> (role: {u['role']})</p>
<div class="grid" id="metrics">Loading...</div></main>
<script>
async function load(){{const r=await fetch('/api/status');const d=await r.json();
document.getElementById('metrics').innerHTML=`
<div class="card"><h3>Server</h3><div class="value" style="color:${'var(--green)' if d.get('server',{}).get('status')=='running' else 'var(--red)'}">${d.get('server',{}).get('status','N/A').upper()}</div><div class="metric-row"><span>PID</span><span>${d.get('server',{}).get('pid','N/A')}</span></div><div class="metric-row"><span>Uptime</span><span>${d.get('server',{}).get('uptime','N/A')}</span></div></div>
<div class="card"><h3>GPU</h3><div class="value">${d.get('gpu',{}).get('name','N/A')}</div><div class="metric-row"><span>VRAM</span><span>${d.get('gpu',{}).get('vram_used_mb',0)} / ${d.get('gpu',{}).get('vram_total_mb',0)} MB</span></div></div>
<div class="card"><h3>Model</h3><div class="value" style="font-size:1rem">${d.get('current_model','N/A')}</div></div>
<div class="card"><h3>Services</h3><div class="metric-row"><span>llama :8080</span><span style="color:${'var(--green)' if d.get('port_8080') else 'var(--red)'}">${'RUNNING' if d.get('port_8080') else 'STOPPED'}</span></div><div class="metric-row"><span>LiteLLM :4000</span><span style="color:${'var(--green)' if d.get('port_4000') else 'var(--red)'}">${'RUNNING' if d.get('port_4000') else 'STOPPED'}</span></div><div class="metric-row"><span>Web CP :8088</span><span style="color:var(--green)">RUNNING</span></div></div>
`;}}load();setInterval(load,5000);
</script></body></html>""")

@app.get("/models", response_class=HTMLResponse)
def page_models(request: Request):
    u = get_current_user(request)
    if not u: return RedirectResponse("/login")
    return HTMLResponse(f"""<!DOCTYPE html><html lang="zh"><head><meta charset="UTF-8"><title>Models | ai-dev-server</title>{PAGE_STYLE}</head><body>
{NAV_HTML}<main><h1>Models</h1><div class="card"><table><thead><tr><th>Name</th><th>File</th><th>Context</th><th>Action</th></tr></thead><tbody id="mt"></tbody></table></div></main>
<script>
async function l(){{const r=await fetch('/api/models');const d=await r.json();
document.getElementById('mt').innerHTML=d.models.map(m=>`<tr><td>${{m.name}}${{m.current?' <span style="background:var(--green);color:#000;padding:2px 6px;border-radius:4px;font-size:.7rem">CURRENT</span>':''}}</td><td>${{m.file}}</td><td>${{m.context||'default'}}</td><td>${{m.current?'Active':\`<button class="btn btn-primary" onclick="sw('\''${{m.name}}'\'')">Switch</button>\`}}</td></tr>`).join('');}}
async function sw(n){{if(!confirm('Switch to '+n+'?'))return;await fetch('/api/model/switch',{{method:'POST',headers:{{'Content-Type':'application/json'}},body:JSON.stringify({{name:n}})}});location.reload();}}l();
</script></body></html>""")

@app.get("/agents", response_class=HTMLResponse)
def page_agents(request: Request):
    u = get_current_user(request)
    if not u: return RedirectResponse("/login")
    return HTMLResponse(f"""<!DOCTYPE html><html lang="zh"><head><meta charset="UTF-8"><title>Agents | ai-dev-server</title>{PAGE_STYLE}</head><body>
{NAV_HTML}<main><h1>Agents</h1><div class="grid" id="sc">Loading...</div></main>
<script>
async function l(){{const r=await fetch('/api/status');const d=await r.json();
document.getElementById('sc').innerHTML=`
<div class="card"><h3>llama-server</h3><div class="metric-row"><span>Port 8080</span><span style="color:${{d.port_8080?'var(--green)':'var(--red)'}}">${{d.port_8080?'RUNNING':'STOPPED'}}</span></div><br><button class="btn" style="background:var(--green);color:#000" onclick="svc('start','llama')">Start</button> <button class="btn" style="background:var(--red)" onclick="svc('stop','llama')">Stop</button></div>
<div class="card"><h3>LiteLLM</h3><div class="metric-row"><span>Port 4000</span><span style="color:${{d.port_4000?'var(--green)':'var(--red)'}}">${{d.port_4000?'RUNNING':'STOPPED'}}</span></div><br><button class="btn" style="background:var(--green);color:#000" onclick="svc('start','litellm')">Start</button> <button class="btn" style="background:var(--red)" onclick="svc('stop','litellm')">Stop</button></div>
<div class="card"><h3>MCP</h3><p style="font-size:.85rem;color:var(--dim)">filesystem git sqlite fetch</p><br><button class="btn" style="background:var(--green);color:#000" onclick="svc('start','mcp')">Start</button> <button class="btn" style="background:var(--red)" onclick="svc('stop','mcp')">Stop</button></div>`;}}
async function svc(a,s){{await fetch('/api/service/'+a,{{method:'POST',headers:{{'Content-Type':'application/json'}},body:JSON.stringify({{service:s}})}});setTimeout(l,2000);}}l();
</script></body></html>""")

@app.get("/logs", response_class=HTMLResponse)
def page_logs(request: Request):
    u = get_current_user(request)
    if not u: return RedirectResponse("/login")
    return HTMLResponse(f"""<!DOCTYPE html><html lang="zh"><head><meta charset="UTF-8"><title>Logs | ai-dev-server</title>{PAGE_STYLE}</head><body>
{NAV_HTML}<main><h1>Logs</h1><div style="display:flex;gap:.5rem;margin-bottom:1rem">
<div class="btn" style="background:var(--accent)" onclick="ld('server',this)">server.log</div>
<div class="btn" onclick="ld('litellm',this)">litellm.log</div>
<div class="btn" onclick="ld('requests',this)">requests</div>
<div class="btn" onclick="ld('web',this)">web.log</div>
</div><div class="card" style="max-height:70vh;overflow-y:auto;font-family:monospace;font-size:.75rem" id="lo"></div></main>
<script>
async function ld(n,el){{document.querySelectorAll('.btn').forEach(b=>b.style.background='');if(el)el.style.background='var(--accent)';const r=await fetch('/api/logs/'+n+'?lines=100');const d=await r.json();document.getElementById('lo').innerHTML=(d.lines||['No data']).map(l=>`<div style="padding:.1rem 0;border-bottom:1px solid #1e293b">${{l.replace(/</g,'&lt;')}}</div>`).join('');}}ld('server',document.querySelector('.btn'));
</script></body></html>""")

@app.get("/security", response_class=HTMLResponse)
def page_security(request: Request):
    u = get_current_user(request)
    if not u: return RedirectResponse("/login")
    return HTMLResponse(f"""<!DOCTYPE html><html lang="zh"><head><meta charset="UTF-8"><title>Security | ai-dev-server</title>{PAGE_STYLE}</head><body>
{NAV_HTML}<main><h1>Security</h1>
<div class="grid" id="sec">Loading...</div></main>
<script>
async function l(){{const[r1,r2,r3,r4]=await Promise.all([fetch('/api/security/users'),fetch('/api/security/apikeys'),fetch('/api/security/audit?lines=20'),fetch('/api/security/statistics')]);const[u,ak,au,st]=await Promise.all([r1.json(),r2.json(),r3.json(),r4.json()]);
document.getElementById('sec').innerHTML=`
<div class="card"><h3>Users</h3>${{(u.users||[]).map(x=>'<div class="metric-row"><span>'+x+'</span></div>').join('')}}</div>
<div class="card"><h3>API Keys</h3>${{(ak.api_keys||[]).map(k=>'<div class="metric-row"><span>'+k.client+'</span><span style="font-family:monospace;font-size:.75rem">'+k.key_preview+'</span></div>').join('')}}</div>
<div class="card"><h3>Audit Trail</h3><div style="max-height:300px;overflow-y:auto;font-family:monospace;font-size:.7rem">${{(au.logs||[]).map(e=>'<div style="padding:.1rem 0;border-bottom:1px solid #1e293b"><span style="color:var(--dim)">'+e.ts+'</span> <span style="color:var(--accent)">'+e.user+'</span> '+e.action+'</div>').join('')||'No events'}}</div></div>
<div class="card"><h3>Statistics</h3><div class="metric-row"><span>Total Actions</span><span>${{st.total_requests||0}}</span></div><div class="metric-row"><span>Active Sessions</span><span>${{st.total_users||0}}</span></div></div>
`;}}l();
</script></body></html>""")

@app.get("/settings", response_class=HTMLResponse)
def page_settings(request: Request):
    u = get_current_user(request)
    if not u: return RedirectResponse("/login")
    return HTMLResponse(f"""<!DOCTYPE html><html lang="zh"><head><meta charset="UTF-8"><title>Settings | ai-dev-server</title>{PAGE_STYLE}</head><body>
{NAV_HTML}<main><h1>Settings</h1>
<div class="card"><h3>API Endpoints</h3>
<div class="metric-row"><span>llama-server</span><span>http://192.168.2.166:8080/v1</span></div>
<div class="metric-row"><span>LiteLLM Gateway</span><span>http://192.168.2.166:4000/v1</span></div>
<div class="metric-row"><span>Web Control Plane</span><span>http://192.168.2.166:8088</span></div></div>
<div class="card"><h3>Config Files</h3>
<div class="metric-row"><span>auth.yaml</span><span>/opt/ai-dev-server/config/auth.yaml</span></div>
<div class="metric-row"><span>api-keys.yaml</span><span>/opt/ai-dev-server/config/api-keys.yaml</span></div>
<div class="metric-row"><span>mcp-permission.yaml</span><span>/opt/ai-dev-server/config/mcp-permission.yaml</span></div>
</div></main></body></html>""")

# ── WebSocket ──────────────────────────────────────────────────────────────
@app.websocket("/ws/metrics")
async def ws_metrics(ws: WebSocket):
    await ws.accept()
    try:
        while True:
            gpu = gpu_metrics(); srv = server_status()
            await ws.send_json({"ts":datetime.now().isoformat(),"gpu":gpu,"server":srv,"model":current_model()})
            await __import__('asyncio').sleep(2)
    except: pass

if __name__ == "__main__":
    uvicorn.run(app, host="0.0.0.0", port=8088, log_level="info")
