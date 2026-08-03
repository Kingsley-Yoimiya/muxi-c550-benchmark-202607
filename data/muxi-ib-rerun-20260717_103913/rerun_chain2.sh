#!/bin/bash
# 续跑 AR@256M scale；可从已完成的 world 跳过
set -uo pipefail
export HTTPS_PROXY=http://127.0.0.1:7897 http_proxy=http://127.0.0.1:7897 NO_PROXY=127.0.0.1,localhost
cd /Users/yinjinrun/random-thing/project/lab-workspace
source scripts/cluster/muxi.env
export CLUSTER_JOB_OVERRIDE=yinjinrun-cs512-20260716-221823
export CLUSTER_JOB=$CLUSTER_JOB_OVERRIDE
export CLUSTER_N_WORKERS=63
source scripts/cluster/job_helpers.sh

MASTER_IP=$(kubectl get pod "${CLUSTER_JOB}-master-0" -o jsonpath='{.status.podIP}')
export MASTER_ADDR="$MASTER_IP"
export AFS_OUT=/afs-a3-weight-share/yinjinrun.p/results/muxi-ib-rerun-20260717_103913
export LOG_DIR=/Users/yinjinrun/random-thing/logs/muxi-ib-rerun-20260717_103913/comm
export OPS=all_reduce
export SIZES=256M
LOG_ROOT=/Users/yinjinrun/random-thing/logs/muxi-ib-rerun-20260717_103913
mkdir -p "$LOG_DIR"
PORT_BASE=29721

is_done() {
  local w=$1 nnodes=$((w / 8))
  local ok
  ok=$(cluster_pod_exec "$CLUSTER_POD" "ls $AFS_OUT/scale_${w}.node_*.done 2>/dev/null | wc -l" | tr -d ' \n')
  [[ "${ok:-0}" -ge "$nnodes" ]]
}

WORLDS=(8 16 32 64 128 256 512)
for idx in "${!WORLDS[@]}"; do
  w=${WORLDS[$idx]}
  port=$((PORT_BASE + idx))
  nnodes=$((w / 8))
  if is_done "$w"; then
    echo "SKIP already done w=$w" | tee -a "$LOG_ROOT/chain2.log"
    continue
  fi
  echo "==== FIRE w=$w port=$port $(date -Iseconds) ====" | tee -a "$LOG_ROOT/chain2.log"
  cluster_pod_exec "$CLUSTER_POD" "rm -f $AFS_OUT/scale_${w}.node_*.done $AFS_OUT/scale_${w}.node_*.fail" || true
  if ! OPS=all_reduce SIZES=256M ./scripts/cluster/fire_nccl_scale_muxi.sh "$w" "$port" >>"$LOG_ROOT/chain2.log" 2>&1; then
    echo "FIRE_SCRIPT_ERR w=$w (continue poll anyway)" | tee -a "$LOG_ROOT/chain2.log"
  fi
  for i in $(seq 1 100); do
    st=$(cluster_pod_exec "$CLUSTER_POD" "
ok=0; fail=0; miss=0
for r in \$(seq 0 $((nnodes - 1))); do
  if [[ -f $AFS_OUT/scale_${w}.node_\$r.done ]]; then ok=\$((ok+1))
  elif [[ -f $AFS_OUT/scale_${w}.node_\$r.fail ]]; then fail=\$((fail+1))
  else miss=\$((miss+1)); fi
done
echo OK=\$ok FAIL=\$fail MISS=\$miss
" 2>/dev/null | tr -d '\r')
    echo "$(date +%H:%M:%S) w=$w $st" | tee -a "$LOG_ROOT/chain2.log"
    ok=$(echo "$st" | sed -n 's/.*OK=\([0-9]*\).*/\1/p')
    fail=$(echo "$st" | sed -n 's/.*FAIL=\([0-9]*\).*/\1/p')
    if [[ "${ok:-0}" -ge "$nnodes" && "${fail:-0}" -eq 0 ]]; then
      cluster_pod_exec "$CLUSTER_POD" "
shopt -s nullglob
parts=(\$(ls '$AFS_OUT'/scale_${w}.rank*.jsonl 2>/dev/null | sort -V))
[[ \${#parts[@]} -gt 0 ]] && cat \"\${parts[@]}\" > '$AFS_OUT/scale_${w}.jsonl'
echo MERGED_\${#parts[@]}
" | tee -a "$LOG_ROOT/chain2.log"
      echo "COMPLETE w=$w $(date -Iseconds)" | tee -a "$LOG_ROOT/chain2.log"
      break
    fi
    if [[ "${fail:-0}" -gt 0 ]]; then
      echo "FAILED w=$w $st" | tee -a "$LOG_ROOT/chain2.log"
      break
    fi
    sleep 20
  done
done

cluster_pod_exec "$CLUSTER_POD" "python3 - <<'PY'
import json, statistics
from pathlib import Path
afs=Path('$AFS_OUT')
rows=[]; w8=None
for w in [8,16,32,64,128,256,512]:
    vals=[]; seen=set()
    files=list(afs.glob(f'scale_{w}.jsonl'))+list(afs.glob(f'scale_{w}.rank*.jsonl'))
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
            if r.get('bus_bw_GBps') is not None:
                vals.append(float(r['bus_bw_GBps']))
    med=statistics.median(vals) if vals else None
    if w==8: w8=med
    keep=(med/w8*100) if (med and w8) else None
    row={'world':w,'n':len(vals),'median_bus_bw':med,
         'min':min(vals) if vals else None,'max':max(vals) if vals else None,
         'p10': (statistics.quantiles(vals,n=10)[0] if len(vals)>=10 else None),
         'keep_pct':keep}
    rows.append(row)
    print(f\"w{w}: n={len(vals)} med={med} min={row['min']} max={row['max']} keep={keep}\")
(afs/'RERUN_SUMMARY.json').write_text(json.dumps({'rows':rows,'w8':w8,'note':'AR@256M only repro'}, indent=2))
print('WROTE RERUN_SUMMARY')
PY
" | tee -a "$LOG_ROOT/chain2.log"

# post counters
cluster_pod_exec "$CLUSTER_POD" "python3 - <<'PY'
from pathlib import Path
out=[]
for hca in sorted(Path('/sys/class/infiniband').iterdir()):
    ports=hca/'ports'
    if not ports.exists(): continue
    for port in sorted(ports.iterdir()):
        cdir=port/'counters'
        if not cdir.exists(): continue
        out.append(f'== {hca.name} port {port.name} ==')
        for name in ['symbol_error','port_rcv_errors','port_xmit_discards','link_downed','port_rcv_remote_physical_errors','local_link_integrity_errors','port_xmit_data','port_rcv_data']:
            p=cdir/name
            if p.exists(): out.append(f'{name}={p.read_text().strip()}')
Path('$AFS_OUT/d0/counters_post.txt').write_text('\\n'.join(out)+'\\n')
print('POST_COUNTERS', len(out))
PY
" | tee -a "$LOG_ROOT/chain2.log"

echo CHAIN2_DONE $(date -Iseconds) | tee -a "$LOG_ROOT/chain2.log"
