#!/usr/bin/env bash
set -uo pipefail
export HTTPS_PROXY=http://127.0.0.1:7897 HTTP_PROXY=http://127.0.0.1:7897
export NO_PROXY=127.0.0.1,localhost
export KUBECONFIG="${KUBECONFIG:-$HOME/.kube/config-vc-c550-h3c-test.yaml}"
JOB=yinjinrun-cs512-20260716-221823
AFS=/afs-a3-weight-share/yinjinrun.p/results/muxi-link-sample-20260717_135116
LOG=/Users/yinjinrun/random-thing/logs/muxi-link-sample-20260717_135116
mkdir -p "$LOG"
kubectl exec ${JOB}-master-0 -- bash -lc "mkdir -p $AFS"

REMOTE_PY=$(cat <<'PY'
from pathlib import Path
import subprocess, datetime, os, sys
out = sys.argv[1]
keys=["symbol_error","link_error_recovery","port_rcv_errors","port_xmit_discards","port_rcv_remote_physical_errors","local_link_integrity_errors","excessive_buffer_overrun_errors","VL15_dropped","port_xmit_wait"]
lines=[]
lines.append("HOST="+subprocess.getoutput("hostname"))
lines.append("TS="+datetime.datetime.now().isoformat())
lines.append("=== ibv_devinfo xscale ===")
dev=subprocess.getoutput("ibv_devinfo 2>&1")
h=None
for line in dev.splitlines():
    if line.startswith("hca_id:"):
        h=line.split()[-1]
    elif "state:" in line and h and h.startswith("xscale"):
        lines.append(line.strip()+" hca="+h)
    elif "link_layer:" in line and h and h.startswith("xscale"):
        lines.append(line.strip()+" hca="+h)
    elif "rate:" in line and h and h.startswith("xscale"):
        lines.append(line.strip()+" hca="+h)
lines.append("=== GID index 5 ===")
for hca in ["xscale_0","xscale_1","xscale_2","xscale_3"]:
    p=Path(f"/sys/class/infiniband/{hca}/ports/1/gids/5")
    lines.append(f"{hca} gid5={p.read_text().strip() if p.exists() else 'NA'}")
lines.append("=== counters ===")
for hca in sorted(Path("/sys/class/infiniband").iterdir()):
    if not hca.name.startswith("xscale"): continue
    ports=hca/"ports"
    if not ports.exists(): continue
    for port in sorted(ports.iterdir()):
        cdir=port/"counters"
        if not cdir.exists(): continue
        vals=[]
        for k in keys:
            f=cdir/k
            vals.append(f"{k}={f.read_text().strip() if f.exists() else '?'}")
        lines.append(f"{hca.name} p{port.name} "+" ".join(vals))
Path(out).write_text("\n".join(lines)+"\nOK\n")
print("WROTE", out)
PY
)

fire_one() {
  local r=$1
  local pod
  if [[ $r -eq 0 ]]; then pod=${JOB}-master-0; else pod=${JOB}-worker-$((r-1)); fi
  local out="$AFS/node_rank${r}.${pod}.txt"
  printf '%s\n' "$REMOTE_PY" | kubectl exec -i "$pod" -- python3 - "$out" >"$LOG/r${r}.log" 2>&1
  echo "ok r=$r ec=$?"
}

# export for parallel subshells: write helper
HELPER="$LOG/_fire_one.sh"
cat > "$HELPER" <<EOF
#!/usr/bin/env bash
export HTTPS_PROXY=$HTTPS_PROXY HTTP_PROXY=$HTTP_PROXY NO_PROXY=$NO_PROXY KUBECONFIG=$KUBECONFIG
JOB=$JOB
AFS=$AFS
LOG=$LOG
REMOTE_PY=\$(cat <<'PY'
$REMOTE_PY
PY
)
r=\$1
if [[ \$r -eq 0 ]]; then pod=\${JOB}-master-0; else pod=\${JOB}-worker-\$((r-1)); fi
out="\$AFS/node_rank\${r}.\${pod}.txt"
printf '%s\\n' "\$REMOTE_PY" | kubectl exec -i "\$pod" -- python3 - "\$out" >"\$LOG/r\${r}.log" 2>&1
echo ok r=\$r
EOF
chmod +x "$HELPER"

RANKS=(0 1 2 4 8 12 16 20 24 32 40 48 56 60 62 63)
printf '%s\n' "${RANKS[@]}" | xargs -P 8 -I{} bash "$HELPER" {}

kubectl exec ${JOB}-master-0 -- bash -lc "
AFS=$AFS
echo files=\$(ls \$AFS/*.txt 2>/dev/null | wc -l)
echo '=== state/link/rate ==='
grep -hE 'state:|link_layer:|rate:' \$AFS/*.txt 2>/dev/null | sort | uniq -c | sort -rn | head -40
echo '=== nonzero interesting counters ==='
python3 - <<'PY'
from pathlib import Path
import re
afs=Path('$AFS')
bad=0; total=0
for f in sorted(afs.glob('*.txt')):
  for line in f.read_text().splitlines():
    if not line.startswith('xscale_'): continue
    if ' p' not in line: continue
    total+=1
    for m in re.finditer(r'(\\w+)=(\\d+)', line):
      k,v=m.group(1),int(m.group(2))
      if k in ('symbol_error','link_error_recovery','port_rcv_errors','port_xmit_discards','port_rcv_remote_physical_errors','local_link_integrity_errors','excessive_buffer_overrun_errors','VL15_dropped') and v>0:
        print(f.name, line); bad+=1; break
print('ports_scanned',total,'ports_with_hard_errors',bad)
PY
echo '=== gid5 uniq ==='
grep -h 'gid5=' \$AFS/*.txt 2>/dev/null | sed 's/.*gid5=//' | sort | uniq -c
" | tee "$LOG/SUMMARY.txt"
