#!/bin/bash
set -uo pipefail
export HTTPS_PROXY=http://127.0.0.1:7897 http_proxy=http://127.0.0.1:7897 NO_PROXY=127.0.0.1,localhost
cd /Users/yinjinrun/random-thing/project/lab-workspace
source scripts/cluster/muxi.env
export CLUSTER_JOB_OVERRIDE=yinjinrun-cs512-20260716-221823
export CLUSTER_JOB=$CLUSTER_JOB_OVERRIDE
export CLUSTER_N_WORKERS=63
export CLUSTER_FANOUT_PARALLEL=16
source scripts/cluster/job_helpers.sh
export MASTER_ADDR=10.120.19.4
export AFS_OUT=/afs-a3-weight-share/yinjinrun.p/results/muxi-ib-rerun-20260717_103913
export LOG_DIR=/Users/yinjinrun/random-thing/logs/muxi-ib-rerun-20260717_103913/comm
export OPS=all_reduce
export SIZES=256M
# slightly fewer iters for speed but still stable
PORT_BASE=29711
WORLDS=(8 16 32 64 128 256 512)
for idx in "${!WORLDS[@]}"; do
  w=${WORLDS[$idx]}
  port=$((PORT_BASE + idx))
  nnodes=$((w / 8))
  echo "==== FIRE w=$w port=$port $(date -Iseconds) ====" | tee -a /Users/yinjinrun/random-thing/logs/muxi-ib-rerun-20260717_103913/chain.log
  cluster_pod_exec "$CLUSTER_POD" "rm -f /afs-a3-weight-share/yinjinrun.p/results/muxi-ib-rerun-20260717_103913/scale_${w}.node_*.done /afs-a3-weight-share/yinjinrun.p/results/muxi-ib-rerun-20260717_103913/scale_${w}.node_*.fail /afs-a3-weight-share/yinjinrun.p/results/muxi-ib-rerun-20260717_103913/scale_${w}.rank*.jsonl /afs-a3-weight-share/yinjinrun.p/results/muxi-ib-rerun-20260717_103913/scale_${w}.jsonl" || true
  OPS=all_reduce SIZES=256M ./scripts/cluster/fire_nccl_scale_muxi.sh "$w" "$port" >>/Users/yinjinrun/random-thing/logs/muxi-ib-rerun-20260717_103913/chain.log 2>&1
  # poll up to ~40 min per scale
  for i in $(seq 1 80); do
    if ./scripts/cluster/poll_nccl_scale_muxi.sh "$w" >>/Users/yinjinrun/random-thing/logs/muxi-ib-rerun-20260717_103913/poll.log 2>&1; then
      echo "COMPLETE w=$w $(date -Iseconds)" | tee -a /Users/yinjinrun/random-thing/logs/muxi-ib-rerun-20260717_103913/chain.log
      break
    fi
    # extract status
    tail -3 /Users/yinjinrun/random-thing/logs/muxi-ib-rerun-20260717_103913/poll.log | tee -a /Users/yinjinrun/random-thing/logs/muxi-ib-rerun-20260717_103913/chain.log
    if grep -q "FAILED scale=$w" /Users/yinjinrun/random-thing/logs/muxi-ib-rerun-20260717_103913/poll.log; then
      echo "FAILED w=$w" | tee -a /Users/yinjinrun/random-thing/logs/muxi-ib-rerun-20260717_103913/chain.log
      break
    fi
    sleep 30
  done
done

# post counters
cluster_pod_exec "$CLUSTER_POD" "
{
  echo '=== POST COUNTERS ==='
  for d in /sys/class/infiniband/*/ports/*/counters; do
    echo \"-- $d --\"
    for c in symbol_error port_rcv_errors port_xmit_discards link_downed port_rcv_remote_physical_errors local_link_integrity_errors; do
      [[ -f $d/$c ]] && echo \"$c=$(cat $d/$c)\"
    done
  done 2>/dev/null | head -120
} > /afs-a3-weight-share/yinjinrun.p/results/muxi-ib-rerun-20260717_103913/d0/post.txt 2>&1
"

# summarize on AFS
cluster_pod_exec "$CLUSTER_POD" "python3 - <<'PY'
import json, statistics
from pathlib import Path
afs=Path('/afs-a3-weight-share/yinjinrun.p/results/muxi-ib-rerun-20260717_103913')
rows=[]
w8=None
for w in [8,16,32,64,128,256,512]:
    vals=[]
    # prefer merged, else rank parts
    files=list(afs.glob(f'scale_{w}.jsonl')) + list(afs.glob(f'scale_{w}.rank*.jsonl'))
    seen=set()
    for f in files:
        for line in open(f):
            if not line.strip(): continue
            try: r=json.loads(line)
            except: continue
            if str(r.get('op','')).lower()!='all_reduce': continue
            if int(r.get('nbytes') or 0)!=268435456: continue
            key=(r.get('rank'), r.get('host'))
            if key in seen: continue
            seen.add(key)
            bw=r.get('bus_bw_GBps')
            if bw is not None: vals.append(float(bw))
    med=statistics.median(vals) if vals else None
    if w==8: w8=med
    keep=(med/w8*100) if (med and w8) else None
    rows.append({'world':w,'n':len(vals),'median_bus_bw':med,'min':min(vals) if vals else None,'max':max(vals) if vals else None,'p10':statistics.quantiles(vals,n=10)[0] if len(vals)>=10 else None,'keep_pct':keep})
    print(f'w{w}: n={len(vals)} med={med} keep={keep}')
(afs/'RERUN_SUMMARY.json').write_text(json.dumps({'rows':rows,'w8':w8}, indent=2))
print('WROTE', afs/'RERUN_SUMMARY.json')
PY
" | tee -a /Users/yinjinrun/random-thing/logs/muxi-ib-rerun-20260717_103913/chain.log

echo CHAIN_DONE $(date -Iseconds) | tee -a /Users/yinjinrun/random-thing/logs/muxi-ib-rerun-20260717_103913/chain.log
