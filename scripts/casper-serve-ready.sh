#!/usr/bin/env bash
# PURPOSE: Answer whether [gpu-host]'s Inkling service can accept a lane dispatch right now, and prove
# it with a real completion rather than a bind-time health answer (trap 50: `ready` fires at bind).
# Exits 0 only when registration is ready, the model is listed, and a real completion came back.
set -u
H=[user]@[ip]
timeout 300 ssh -o BatchMode=yes "$H" 'bash -s' <<'REMOTE'
set -u
for i in $(seq 1 30); do
  r=$(curl -s --max-time 4 http://127.0.0.1:8402/v1/status 2>/dev/null | python3 -c "
import json,sys
try: d=json.load(sys.stdin)
except Exception: print('?'); raise SystemExit
m=(d.get('data') or [{}])[0]; print((m.get('loom') or {}).get('registration') or '?')" 2>/dev/null)
  [ "$r" = "ready" ] && break
  [ "$i" = "30" ] && { echo "NOT READY: registration=$r"; exit 1; }
  sleep 4
done
n=$(curl -s --max-time 6 http://127.0.0.1:8402/v1/models | python3 -c "import json,sys;print(len(json.load(sys.stdin).get('data') or []))" 2>/dev/null)
[ "${n:-0}" -ge 1 ] || { echo "NOT READY: no models listed"; exit 1; }
probe=$(curl -s --max-time 90 http://127.0.0.1:8402/v1/chat/completions -H 'content-type: application/json' \
  -d '{"model":"inkling-4x192k-agent","messages":[{"role":"user","content":"Reply with exactly: READY"}],"max_tokens":64,"temperature":0}' \
  | python3 -c "import json,sys;d=json.load(sys.stdin);print((d['choices'][0]['message'].get('content') or '').strip())" 2>/dev/null)
[ -n "$probe" ] || { echo "NOT READY: completion returned nothing"; exit 1; }
echo "READY: models=$n probe=$probe"
REMOTE
