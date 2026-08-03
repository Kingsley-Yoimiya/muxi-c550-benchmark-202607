#!/bin/bash
export HTTPS_PROXY=http://127.0.0.1:7897 http_proxy=http://127.0.0.1:7897 NO_PROXY=127.0.0.1,localhost
export PATH="/usr/local/bin:/opt/homebrew/bin:/usr/bin:/bin:$PATH"
cd /Users/yinjinrun/random-thing/project/lab-workspace || exit 0
source scripts/cluster/muxi.env
export CLUSTER_JOB_OVERRIDE=yinjinrun-cs512-20260716-221823
export CLUSTER_JOB=$CLUSTER_JOB_OVERRIDE
export CLUSTER_N_WORKERS=63
source scripts/cluster/job_helpers.sh
AFS_OUT=/afs-a3-weight-share/yinjinrun.p/results/muxi-ib-rerun-20260717_103913
LOG=/Users/yinjinrun/random-thing/logs/muxi-ib-rerun-20260717_103913
export AFS_OUT LOG_DIR=$LOG/comm OPS=all_reduce SIZES=256M
MASTER_IP=$(kubectl get pod ${CLUSTER_JOB}-master-0 -o jsonpath='{.status.podIP}' 2>/dev/null) || exit 0
export MASTER_ADDR=$MASTER_IP
exec >>"$LOG/advance.log" 2>&1
echo "---- $(date -Iseconds) ----"

# lock (macOS 无 flock)
LOCKDIR="$LOG/advance.lockdir"
if ! mkdir "$LOCKDIR" 2>/dev/null; then
  # stale > 30min?
  if [[ -n "$(find "$LOCKDIR" -maxdepth 0 -mmin +30 2>/dev/null)" ]]; then
    rmdir "$LOCKDIR" 2>/dev/null || rm -rf "$LOCKDIR"
    mkdir "$LOCKDIR" 2>/dev/null || { echo busy; exit 0; }
  else
    echo busy; exit 0
  fi
fi
trap 'rmdir "$LOCKDIR" 2>/dev/null || true' EXIT

status_world() {
  local w=$1 n=$((w/8))
  cluster_pod_exec "$CLUSTER_POD" "
ok=\$(ls $AFS_OUT/scale_${w}.node_*.done 2>/dev/null | wc -l | tr -d ' ')
fail=\$(ls $AFS_OUT/scale_${w}.node_*.fail 2>/dev/null | wc -l | tr -d ' ')
alive=\$(ps -eo args | grep -c '[t]orchrun' || true)
echo \$ok \$fail \$alive
" 2>/dev/null
}

PORTS=(29711 29722 29731 29741 29751 29761 29771)
WORLDS=(8 16 32 64 128 256 512)
for i in "${!WORLDS[@]}"; do
  w=${WORLDS[$i]}
  n=$((w/8))
  read -r ok fail alive <<<"$(status_world $w)"
  echo "w$w ok=${ok:-?} fail=${fail:-?} alive=${alive:-?}"
  if [[ "${ok:-0}" -ge "$n" ]]; then
    # merge if needed
    cluster_pod_exec "$CLUSTER_POD" "
shopt -s nullglob
parts=(\$(ls $AFS_OUT/scale_${w}.rank*.jsonl 2>/dev/null | sort -V))
[[ \${#parts[@]} -gt 0 && ! -s $AFS_OUT/scale_${w}.jsonl ]] && cat \"\${parts[@]}\" > $AFS_OUT/scale_${w}.jsonl
" >/dev/null 2>&1 || true
    continue
  fi
  if [[ "${fail:-0}" -gt 0 ]]; then echo "FAIL sticky w=$w"; exit 0; fi
  if [[ "${alive:-0}" -gt 0 ]]; then echo "still running w=$w"; exit 0; fi
  # need to fire this world
  port=${PORTS[$i]}
  echo "FIRE w=$w port=$port"
  cluster_pod_exec "$CLUSTER_POD" "rm -f $AFS_OUT/scale_${w}.node_*.done $AFS_OUT/scale_${w}.node_*.fail" || true
  OPS=all_reduce SIZES=256M ./scripts/cluster/fire_nccl_scale_muxi.sh "$w" "$port" || true
  exit 0
done

# all done -> summarize once
if [[ -f $LOG/ALL_DONE ]]; then exit 0; fi
cluster_pod_exec "$CLUSTER_POD" "python3 - <<'PY'
import json,statistics
from pathlib import Path
afs=Path('$AFS_OUT')
rows=[]; w8=None
for w in [8,16,32,64,128,256,512]:
    vals=[]; seen=set()
    for f in list(afs.glob(f'scale_{w}.jsonl'))+list(afs.glob(f'scale_{w}.rank*.jsonl')):
        for line in open(f):
            if not line.strip(): continue
            try: r=json.loads(line)
            except: continue
            if str(r.get('op','')).lower()!='all_reduce': continue
            if int(r.get('nbytes') or 0)!=268435456: continue
            key=(r.get('rank'),r.get('host'))
            if key in seen: continue
            seen.add(key)
            if r.get('bus_bw_GBps') is not None: vals.append(float(r['bus_bw_GBps']))
    med=statistics.median(vals) if vals else None
    if w==8: w8=med
    rows.append({'world':w,'n':len(vals),'median_bus_bw':med,'min':min(vals) if vals else None,'max':max(vals) if vals else None,'keep_pct':(med/w8*100 if med and w8 else None)})
    print('w',w,'n',len(vals),'med',med)
(afs/'RERUN_SUMMARY.json').write_text(json.dumps({'rows':rows,'w8':w8},indent=2))
PY
" | tee "$LOG/summary_snip.txt"
date -Iseconds > "$LOG/ALL_DONE"
echo ALL_WORLDS_DONE
