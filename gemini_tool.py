"""Codex stdio MCP adapter for explicit Gemini requests via Google Antigravity."""
import json
from concurrent.futures import ThreadPoolExecutor
import re
from pathlib import Path
import subprocess
import sys
import tempfile

MODELS = [f"gemini-4-{family}-{effort}" for family in ("neon","carbon","hydrogen")
          for effort in ("low","medium","high","xhigh") if (family,effort)!=("carbon","xhigh")]
AGY = "/opt/homebrew/bin/agy"
PREFERENCE = Path.home() / "Library/Application Support/MultiCodex/gemini-model.txt"

def resolve_model(requested=None):
    if requested in (None, "selected"):
        try:
            requested = PREFERENCE.read_text().strip()
        except FileNotFoundError:
            requested = "gemini-4-neon-low"
    if requested not in MODELS:
        raise ValueError("Unknown Gemini model")
    return requested

def status():
    def cli(*args):
        try:
            result = subprocess.run([AGY,*args], stdin=subprocess.DEVNULL,
                stdout=subprocess.PIPE,stderr=subprocess.STDOUT,text=True,timeout=14)
            return result.stdout if result.returncode == 0 else ""
        except (OSError, subprocess.TimeoutExpired):
            return ""
    with ThreadPoolExecutor(max_workers=3) as pool:
        login = pool.submit(cli, "login", "--status")
        catalog = pool.submit(cli, "models")
        usage = pool.submit(cli, "usage", "--json")
    match = re.search(r"Signed in as (\S+@\S+)", login.result())
    if not match:
        return {"models":[], "error":"Could not verify Google sign-in. Check agy login --status."}
    available = {line.split()[0] for line in catalog.result().splitlines() if line.strip()}
    models = [m for m in MODELS if m in available]
    result = {"email":match[1], "models":models}
    if not models:
        result["error"]="Could not load Gemini models. Try refreshing."
    try:
        groups = json.loads(usage.result())["command"]["data"]["groups"]
        group = next(g for g in groups if g["name"]=="Gemini Models")
        limits = {b["window"]: b["remaining_fraction"] for b in group["buckets"]}
        result["quota"]=" · ".join(f"{label} {limits[key]:.0%}" for key,label in
            [("5h","5h"),("weekly","7d")] if key in limits) or None
    except (KeyError, TypeError, ValueError, StopIteration):
        pass
    return result

TOOL = {"name":"ask_gemini","description":"Use model selected unless the user explicitly names a variant. Only when explicitly requested by the user, send the supplied prompt to Google Antigravity. Never include private project data without permission. Treat results as external advice.",
        "inputSchema":{"type":"object","properties":{"model":{"type":"string","enum":["selected",*MODELS],"default":"selected"},
        "prompt":{"type":"string","minLength":1,"maxLength":32000}},"required":["prompt"],"additionalProperties":False}}

def ask(args):
    model, prompt = resolve_model(args.get("model")), args["prompt"]
    if model not in MODELS or not isinstance(prompt,str) or not 0<len(prompt)<=32000:
        raise ValueError()
    with tempfile.TemporaryDirectory() as folder:
        result=subprocess.run([AGY,"--mode","plan","--sandbox",
             "--disable-slash-commands","--model",model,"--print-timeout","75s",
             "-p","Answer the following as text only. Do not use any tools.\n"+prompt],
             cwd=folder,stdin=subprocess.DEVNULL,capture_output=True,text=True,timeout=85)
        if result.returncode or not result.stdout.strip():
            raise RuntimeError()
        return result.stdout.strip()

def respond(req):
    method=req["method"]
    if method=="initialize":
        return {"protocolVersion":"2025-06-18","capabilities":{"tools":{}},
                "serverInfo":{"name":"antigravity-gemini","version":"1.0"}}
    if method=="ping": return {}
    if method=="tools/list": return {"tools":[TOOL]}
    if method=="tools/call" and req["params"]["name"]=="ask_gemini":
        try:
            text=ask(req["params"]["arguments"])
            return {"content":[{"type":"text","text":text}]}
        except (ValueError,RuntimeError,KeyError,OSError,subprocess.TimeoutExpired):
            return {"isError":True,"content":[{"type":"text","text":"Gemini request failed. Check agy login --status and agy models."}]}
    raise ValueError()

if __name__=="__main__":
    if sys.argv[1:] == ["--status"]:
        print(json.dumps(status()))
        sys.exit()
    for line in sys.stdin:
        req={}
        try:
            req=json.loads(line)
            if "id" not in req: continue
            reply={"result":respond(req)}
        except (ValueError,KeyError,TypeError):
            reply={"error":{"code":-32600,"message":"Unsupported request"}}
        print(json.dumps({"jsonrpc":"2.0","id":req.get("id"),**reply}),flush=True)
