#!/usr/bin/env bash
set -uo pipefail
export HTTPS_PROXY=http://127.0.0.1:7897 HTTP_PROXY=http://127.0.0.1:7897
export NO_PROXY=127.0.0.1,localhost
export KUBECONFIG=$HOME/.kube/config-vc-c550-h3c-test.yaml
JOB=yinjinrun-cs512-20260716-221823
AFS=/afs-a3-weight-share/yinjinrun.p/results/muxi-ib-rerun-20260717_103913
LOG=/Users/yinjinrun/random-thing/logs/muxi-ib-rerun-20260717_103913
exec >>"$LOG/tick_check.log" 2>&1
echo "---- $(date -Iseconds) ----"
kubectl exec ${JOB}-master-0 -- bash -lc "
AFS=$AFS
for w in 8 16 32 64 128 256 512; do
  n=\$((w/8)); ok=\$(ls \$AFS/scale_\${w}.node_*.done 2>/dev/null|wc -l|tr -d ' ')
  fail=\$(ls \$AFS/scale_\${w}.node_*.fail 2>/dev/null|wc -l|tr -d ' ')
  echo w\$w ok=\$ok/\$n fail=\$fail
done
" || echo API_FAIL
# if w512 incomplete and few alive, parallel refill
ok=$(kubectl exec ${JOB}-master-0 -- bash -lc "ls $AFS/scale_512.node_*.done 2>/dev/null|wc -l" 2>/dev/null | tr -d ' ')
alive=0
for r in 0 16 32 48 63; do
  if [[ $r -eq 0 ]]; then pod=${JOB}-master-0; else pod=${JOB}-worker-$((r-1)); fi
  n=$(kubectl exec "$pod" -- bash -lc 'ps -eo args | grep -c "[/]opt/conda/bin/torchrun --nnodes=64" || true' 2>/dev/null || echo 0)
  [[ "${n:-0}" -ge 1 ]] && alive=$((alive+1))
done
echo "sample_alive_slots=$alive/5 done=$ok"
if [[ "${ok:-0}" -ge 64 ]]; then
  echo W512_DONE
  # summarize once
  [[ -f $LOG/ALL_DONE ]] && exit 0
  kubectl exec ${JOB}-master-0 -- python3 -c '
import json,statistics
from pathlib import Path
afs=Path("'"$AFS"'")
w8=None; rows=[]
for w in [8,16,32,64,128,256,512]:
  vals=[]; seen=set()
  for f in list(afs.glob("scale_{}.jsonl".format(w)))+list(afs.glob("scale_{}.rank*.jsonl".format(w))):
    for line in open(f):
      if not line.strip(): continue
      try: r=json.loads(line)
      except: continue
      if str(r.get("op","")).lower()!="all_reduce": continue
      if int(r.get("nbytes") or 0)!=268435456: continue
      key=(r.get("rank"),r.get("host"))
      if key in seen: continue
      seen.add(key)
      if r.get("bus_bw_GBps") is not None: vals.append(float(r["bus_bw_GBps"]))
  med=statistics.median(vals) if vals else None
  if w==8: w8=med
  keep=(med/w8*100.0) if (med is not None and w8) else None
  rows.append({"world":w,"n":len(vals),"median_bus_bw":med,"keep_pct":keep})
  print("w{} n={} med={} keep%={}".format(w,len(vals),med,keep))
import json as J
(afs/"RERUN_SUMMARY.json").write_text(J.dumps({"rows":rows,"w8":w8},indent=2))
'
  date -Iseconds > "$LOG/ALL_DONE"
fi
