#!/usr/bin/env bash
# Overnight chain — resilient, line-buffered
set -uo pipefail
LOG_ROOT="$(cd "$(dirname "$0")" && pwd)"
JOB=yinjinrun-cs512-20260716-221823
LW=/Users/yinjinrun/random-thing/project/lab-workspace
AFS_COMM=/afs-a3-weight-share/yinjinrun.p/results/muxi-ib-gate-20260716_222055
DEST=/Users/yinjinrun/Codespace/myportal/results/muxi-h3c/20260716_222055-overnight512
export CLUSTER_JOB_OVERRIDE=$JOB CLUSTER_N_WORKERS=63 CLUSTER_FANOUT_PARALLEL=24 PYTHONUNBUFFERED=1
cd "$LW"
source scripts/cluster/muxi.env
source scripts/cluster/job_helpers.sh

log() { echo "[$(date '+%F %T')] $*" | tee -a "$LOG_ROOT/chain.log"; }

wait_done() {
  local afs="$1" expect="$2" poll_sec="${3:-90}" max="${4:-120}"
  local i done_n jsonl_n
  for i in $(seq 1 "$max"); do
    st=$(cluster_pod_exec "$CLUSTER_POD" "
done=\$(ls -1 '$afs'/*.done 2>/dev/null | wc -l | tr -d ' ')
jsonl=\$(ls -1 '$afs'/smoke.*.jsonl '$afs'/sentinel.*.jsonl '$afs'/constitution512.*.jsonl '$afs'/*.jsonl 2>/dev/null | wc -l | tr -d ' ')
echo DONE=\$done JSONL=\$jsonl
" | tail -1)
    log "wait $afs :: $st"
    done_n=$(echo "$st" | sed -n 's/.*DONE=\([0-9]*\).*/\1/p')
    jsonl_n=$(echo "$st" | sed -n 's/.*JSONL=\([0-9]*\).*/\1/p')
    # accept either done markers or 64 host jsonl shards
    if [[ -n "$done_n" && "$done_n" -ge "$expect" ]]; then log "DONE_MARKERS"; return 0; fi
    if [[ -n "$jsonl_n" && "$jsonl_n" -ge "$expect" ]]; then
      # ensure no screen.py on master (proxy)
      if ! cluster_pod_exec "$CLUSTER_POD" "ps -eo args | awk '/python/ && /screen.py/ {found=1} END{exit found?0:1}'" >/dev/null 2>&1; then
        # still may run on workers — count alive sample of 8 pods
        alive=0
        for p in master-0 worker-0 worker-10 worker-20 worker-30 worker-40 worker-50 worker-60; do
          cluster_pod_exec "${JOB}-$p" "ps -eo args | awk '/python/ && /screen.py/ {found=1} END{exit found?0:1}'" >/dev/null 2>&1 && alive=$((alive+1)) || true
        done
        log "sample_alive=$alive"
        if [[ "$alive" -eq 0 ]]; then log "JSONL_COMPLETE"; return 0; fi
      fi
    fi
    sleep "$poll_sec"
  done
  log "WAIT_TIMEOUT $afs"
  return 1
}

aggregate_dir() {
  local afs="$1" stem="$2"
  cluster_pod_exec "$CLUSTER_POD" "
set -e
cd '$AFS_CS'
python - <<PY
from card_screen.cluster.aggregate import aggregate
from pathlib import Path
parent=Path('$afs')
cands=sorted([p for p in parent.glob('*.jsonl') if 'merged' not in p.name and 'cluster' not in p.name])
print('cands', len(cands))
merged=parent/'${stem}.merged.jsonl'
with merged.open('w') as w:
  for c in cands:
    t=c.read_text(); w.write(t); 
    if t and not t.endswith('\n'): w.write('\n')
s=aggregate(str(merged), slow_frac=0.2)
print('n_cards', s.get('n_cards'))
print('summary', s.get('summary'))
PY
"
}

log "PHASE wait smoke"
wait_done /afs-a3-weight-share/yinjinrun.p/results/card_screen-20260716_222055-muxi-smoke512 64 90 100 || true
aggregate_dir /afs-a3-weight-share/yinjinrun.p/results/card_screen-20260716_222055-muxi-smoke512 smoke || true

log "PHASE sentinel launch"
mkdir -p "$LOG_ROOT/sentinel_durable"
# sync smoke512 config too
cluster_pod_exec "$CLUSTER_POD" "true"
CASE_NAME=sentinel RUN_ID=20260716_222055-muxi-sentinel512 \
  CONFIG_NAME=config.phase1_sentinel.yaml \
  CONFIG_SRC=$LW/projects/CARD_SCREEN/config.phase1_sentinel.yaml \
  SDC_ROUNDS=1 GEMM_N=4096 SUSTAINED_S=8 \
  LOG_DIR=$LOG_ROOT/sentinel_durable \
  ./scripts/cluster/fire_screen_durable_muxi.sh | tee -a "$LOG_ROOT/chain.log" || true
wait_done /afs-a3-weight-share/yinjinrun.p/results/card_screen-20260716_222055-muxi-sentinel512 64 90 100 || true
aggregate_dir /afs-a3-weight-share/yinjinrun.p/results/card_screen-20260716_222055-muxi-sentinel512 sentinel || true

log "PHASE constitution launch"
mkdir -p "$LOG_ROOT/constitution_durable"
CASE_NAME=constitution512 RUN_ID=20260716_222055-muxi-constitution512 \
  CONFIG_NAME=config.constitution128.yaml \
  CONFIG_SRC=$LW/projects/CARD_SCREEN/config.constitution128.yaml \
  SDC_ROUNDS=5 GEMM_N=8192 SUSTAINED_S=30 \
  LOG_DIR=$LOG_ROOT/constitution_durable \
  ./scripts/cluster/fire_screen_durable_muxi.sh | tee -a "$LOG_ROOT/chain.log" || true
wait_done /afs-a3-weight-share/yinjinrun.p/results/card_screen-20260716_222055-muxi-constitution512 64 120 200 || true
aggregate_dir /afs-a3-weight-share/yinjinrun.p/results/card_screen-20260716_222055-muxi-constitution512 constitution512 || true

log "PHASE scale 32..512"
MASTER_IP=$(kubectl --kubeconfig=$CLUSTER_KUBECONFIG get pod ${JOB}-master-0 -o jsonpath='{.status.podIP}')
export MASTER_ADDR=$MASTER_IP AFS_OUT=$AFS_COMM LOG_DIR=$LOG_ROOT/comm
port=29650
for world in 32 64 128 256 512; do
  log "FIRE world=$world"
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
echo OK=\$ok FAIL=\$fail MISS=\$miss
" | tail -1)
    log "w${world} $st"
    [[ "$st" == "OK=${nnodes} FAIL=0 MISS=0" ]] && { ok=1; break; }
    [[ "$st" == *"FAIL="* && "$st" != *"FAIL=0"* ]] && break
    sleep 20
  done
  [[ $ok -eq 1 ]] || { log "STOP_SCALE at $world"; break; }
  port=$((port+1))
done

log "PHASE pull"
mkdir -p "$DEST"
for pair in \
  "smoke_durable:/afs-a3-weight-share/yinjinrun.p/results/card_screen-20260716_222055-muxi-smoke512" \
  "sentinel_durable:/afs-a3-weight-share/yinjinrun.p/results/card_screen-20260716_222055-muxi-sentinel512" \
  "constitution_durable:/afs-a3-weight-share/yinjinrun.p/results/card_screen-20260716_222055-muxi-constitution512" \
  "comm:$AFS_COMM"; do
  name=${pair%%:*}; afs=${pair#*:}
  mkdir -p "$DEST/$name"
  cluster_pod_exec_i "$CLUSTER_POD" "tar -C $afs -cf - ." >"/tmp/pull_$name.tar" 2>/dev/null || true
  tar -xf "/tmp/pull_$name.tar" -C "$DEST/$name" 2>/dev/null || true
done
cp -f "$LW/reports/rounds/muxi_ib_gate_h3c_20260716.md" "$DEST/comm/" 2>/dev/null || true
log "CHAIN_DONE"
touch "$LOG_ROOT/CHAIN_DONE"
