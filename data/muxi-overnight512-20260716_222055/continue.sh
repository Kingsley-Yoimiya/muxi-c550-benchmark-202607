#!/usr/bin/env bash
set -uo pipefail
LOG_ROOT="$(cd "$(dirname "$0")" && pwd)"
JOB=yinjinrun-cs512-20260716-221823
LW=/Users/yinjinrun/random-thing/project/lab-workspace
AFS_COMM=/afs-a3-weight-share/yinjinrun.p/results/muxi-ib-gate-20260716_222055
DEST=/Users/yinjinrun/Codespace/myportal/results/muxi-h3c/20260716_222055-overnight512
export CLUSTER_JOB_OVERRIDE=$JOB CLUSTER_N_WORKERS=63 CLUSTER_FANOUT_PARALLEL=24
cd "$LW"
source scripts/cluster/muxi.env
source scripts/cluster/job_helpers.sh
# job_helpers 打开了 set -e；夜间链必须容错
set +e
set -uo pipefail
log(){ echo "[$(date '+%F %T')] $*" | tee -a "$LOG_ROOT/continue.log"; }

wait_afs() {
  local afs="$1" expect="$2" sec="${3:-90}" max="${4:-100}"
  local i st d j
  for i in $(seq 1 "$max"); do
    st=$(cluster_pod_exec "$CLUSTER_POD" "d=\$(ls -1 $afs/*.done 2>/dev/null | wc -l | tr -d ' '); j=\$(ls -1 $afs/sentinel.*.jsonl $afs/constitution512.*.jsonl $afs/smoke.*.jsonl 2>/dev/null | wc -l | tr -d ' '); echo DONE=\$d JSONL=\$j" 2>/dev/null | tail -1)
    log "wait[$i] $afs :: $st"
    d=$(echo "$st" | sed -n 's/.*DONE=\([0-9]*\).*/\1/p')
    j=$(echo "$st" | sed -n 's/.*JSONL=\([0-9]*\).*/\1/p')
    if [[ -n "${d:-}" && "$d" -ge "$expect" ]]; then return 0; fi
    if [[ -n "${j:-}" && "$j" -ge "$expect" ]]; then return 0; fi
    sleep "$sec"
  done
  return 1
}

agg() {
  local out="$1"
  cluster_pod_exec "$CLUSTER_POD" "
cd $AFS_CS
python - <<PY
from card_screen.cluster.aggregate import aggregate
s=aggregate('$out', slow_frac=0.2)
print('n_cards', s.get('n_cards'))
print('summary', s.get('summary'))
PY
" | tee -a "$LOG_ROOT/continue.log"
}

log "wait sentinel"
wait_afs /afs-a3-weight-share/yinjinrun.p/results/card_screen-20260716_222055-muxi-sentinel512 60 60 80 || true
agg /afs-a3-weight-share/yinjinrun.p/results/card_screen-20260716_222055-muxi-sentinel512/sentinel.jsonl || true

log "launch constitution"
mkdir -p "$LOG_ROOT/constitution_durable"
CASE_NAME=constitution512 RUN_ID=20260716_222055-muxi-constitution512 \
  CONFIG_NAME=config.constitution128.yaml \
  CONFIG_SRC=$LW/projects/CARD_SCREEN/config.constitution128.yaml \
  SDC_ROUNDS=5 GEMM_N=8192 SUSTAINED_S=30 \
  LOG_DIR=$LOG_ROOT/constitution_durable \
  ./scripts/cluster/fire_screen_durable_muxi.sh | tee -a "$LOG_ROOT/continue.log" || true

log "wait constitution"
wait_afs /afs-a3-weight-share/yinjinrun.p/results/card_screen-20260716_222055-muxi-constitution512 64 120 200 || true
agg /afs-a3-weight-share/yinjinrun.p/results/card_screen-20260716_222055-muxi-constitution512/constitution512.jsonl || true

log "scale campaign"
MASTER_IP=$(kubectl --kubeconfig=$CLUSTER_KUBECONFIG get pod ${JOB}-master-0 -o jsonpath='{.status.podIP}')
export MASTER_ADDR=$MASTER_IP AFS_OUT=$AFS_COMM LOG_DIR=$LOG_ROOT/comm
port=29650
for world in 32 64 128 256 512; do
  log "FIRE $world"
  nnodes=$((world/8))
  cluster_pod_exec "$CLUSTER_POD" "rm -f $AFS_OUT/scale_${world}.node_*.done $AFS_OUT/scale_${world}.node_*.fail" || true
  ./scripts/cluster/fire_nccl_scale_muxi.sh "$world" "$port" || true
  ok=0
  for i in $(seq 1 90); do
    st=$(cluster_pod_exec "$CLUSTER_POD" "
ok=0; fail=0; miss=0
for r in \$(seq 0 $((nnodes-1))); do
  if [[ -f $AFS_OUT/scale_${world}.node_\$r.done ]]; then ok=\$((ok+1))
  elif [[ -f $AFS_OUT/scale_${world}.node_\$r.fail ]]; then fail=\$((fail+1))
  else miss=\$((miss+1)); fi
done
echo OK=\$ok FAIL=\$fail MISS=\$miss" | tail -1)
    log "w$world $st"
    [[ "$st" == "OK=${nnodes} FAIL=0 MISS=0" ]] && { ok=1; break; }
    [[ "$st" == *"FAIL="* && "$st" != *"FAIL=0"* ]] && break
    sleep 20
  done
  [[ $ok -eq 1 ]] || { log "STOP at $world"; break; }
  port=$((port+1))
done

log "pull"
mkdir -p "$DEST"
for name_afs in \
  "smoke_durable:/afs-a3-weight-share/yinjinrun.p/results/card_screen-20260716_222055-muxi-smoke512" \
  "sentinel_durable:/afs-a3-weight-share/yinjinrun.p/results/card_screen-20260716_222055-muxi-sentinel512" \
  "constitution_durable:/afs-a3-weight-share/yinjinrun.p/results/card_screen-20260716_222055-muxi-constitution512" \
  "comm:$AFS_COMM"; do
  name=${name_afs%%:*}; afs=${name_afs#*:}
  mkdir -p "$DEST/$name"
  cluster_pod_exec_i "$CLUSTER_POD" "tar -C $afs -cf - ." >"/tmp/pull_$name.tar" || true
  tar -xf "/tmp/pull_$name.tar" -C "$DEST/$name" 2>/dev/null || true
done
cp -f "$LW/reports/rounds/muxi_ib_gate_h3c_20260716.md" "$DEST/comm/" 2>/dev/null || true
cp -f "$LOG_ROOT/smoke_aggregate.txt" "$DEST/" 2>/dev/null || true
log "CONTINUE_DONE"
touch "$LOG_ROOT/CONTINUE_DONE"
