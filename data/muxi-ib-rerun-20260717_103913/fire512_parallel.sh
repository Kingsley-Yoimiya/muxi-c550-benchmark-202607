#!/usr/bin/env bash
# 并行点火 w512（本机 kubectl + Clash）；缺 rank 可续补
set -uo pipefail
export HTTPS_PROXY="${HTTPS_PROXY:-http://127.0.0.1:7897}"
export HTTP_PROXY="${HTTP_PROXY:-http://127.0.0.1:7897}"
export https_proxy="$HTTPS_PROXY" http_proxy="$HTTP_PROXY"
export NO_PROXY="127.0.0.1,localhost" no_proxy="$NO_PROXY"
export KUBECONFIG="${KUBECONFIG:-$HOME/.kube/config-vc-c550-h3c-test.yaml}"
export CLUSTER_JOB_OVERRIDE=yinjinrun-cs512-20260716-221823
export CLUSTER_N_WORKERS=63
cd /Users/yinjinrun/random-thing/project/lab-workspace
source scripts/cluster/muxi.env
# 不 source job_helpers（其 set -e 会搅乱并行）
export CLUSTER_JOB=$CLUSTER_JOB_OVERRIDE
export CLUSTER_POD=${CLUSTER_JOB}-master-0

WORLD=512
MASTER_PORT="${1:-29774}"
PARALLEL="${PARALLEL:-16}"
NPROC=8
nnodes=64
JOB=$CLUSTER_JOB
AFS_OUT=/afs-a3-weight-share/yinjinrun.p/results/muxi-ib-rerun-20260717_103913
AFS_SCRIPTS=/afs-a3-weight-share/yinjinrun.p/lab-workspace/scripts/cluster
LOG_DIR=/Users/yinjinrun/random-thing/logs/muxi-ib-rerun-20260717_103913/comm
mkdir -p "$LOG_DIR"
out="$AFS_OUT/scale_${WORLD}.jsonl"

MASTER_ADDR=$(kubectl get pod ${CLUSTER_POD} -o jsonpath='{.status.podIP}')
echo "PARALLEL_FIRE world=$WORLD port=$MASTER_PORT P=$PARALLEL master=$MASTER_ADDR $(date -Iseconds)"

kubectl exec "$CLUSTER_POD" -- bash -lc "mkdir -p '$AFS_SCRIPTS' '$AFS_OUT'" >/dev/null
kubectl exec -i "$CLUSTER_POD" -- bash -c "cat > $AFS_SCRIPTS/nccl_torch_bench.py" \
  < scripts/cluster/nccl_torch_bench.py >/dev/null

fire_one() {
  local r=$1
  local pod
  if [[ $r -eq 0 ]]; then pod=${JOB}-master-0; else pod=${JOB}-worker-$((r-1)); fi
  local donef="$AFS_OUT/scale_${WORLD}.node_${r}.done"
  local failf="$AFS_OUT/scale_${WORLD}.node_${r}.fail"
  local rlog="$AFS_OUT/scale_${WORLD}.node_${r}.log"
  local run_local="/tmp/run_nccl_scale_${WORLD}_node_${r}.sh"
  local flog="$LOG_DIR/scale${WORLD}_noderank${r}.pfire.log"

  # 已在跑则跳过
  local running
  running=$(kubectl exec "$pod" -- bash -lc 'ps -eo args | grep -c "[/]opt/conda/bin/torchrun --nnodes=64" || true' 2>/dev/null || echo 0)
  if [[ "${running:-0}" -ge 1 ]]; then
    echo "skip r=$r"
    return 0
  fi

  local run_body
  run_body=$(cat <<EOF
#!/usr/bin/env bash
export PATH="/opt/conda/bin:\${PATH:-/usr/bin}"
export PYTHONUNBUFFERED=1
export NCCL_SOCKET_IFNAME=eth0 MCCL_SOCKET_IFNAME=eth0 GLOO_SOCKET_IFNAME=eth0
export NCCL_IB_HCA=xscale_0,xscale_1,xscale_2,xscale_3
export MCCL_IB_HCA=xscale_0,xscale_1,xscale_2,xscale_3
export NCCL_DEBUG=WARN MCCL_DEBUG=WARN FORCE_ACTIVE_WAIT=2
export NCCL_IB_GID_INDEX=5 MCCL_IB_GID_INDEX=5
export MCCL_IB_TC=128 MCCL_ENABLE_VSWITCH=1 MCCL_PCIE_BUFFER_MODE=0
rm -f '$donef' '$failf'
cp -f '$AFS_SCRIPTS/nccl_torch_bench.py' /tmp/nccl_torch_bench.py
/opt/conda/bin/torchrun --nnodes=$nnodes --node_rank=$r --nproc_per_node=$NPROC \
  --master_addr=$MASTER_ADDR --master_port=$MASTER_PORT \
  /tmp/nccl_torch_bench.py --ops 'all_reduce' --sizes '256M' --out '$out' \
  >'$rlog' 2>&1
ec=\$?
if [[ \$ec -eq 0 ]]; then echo OK >'$donef'; else echo FAIL >'$failf'; fi
exit \$ec
EOF
)

  for attempt in 1 2 3; do
    printf '%s\n' "$run_body" | kubectl exec -i "$pod" -- bash -c "cat > $run_local && chmod +x $run_local" >"$flog" 2>&1 || true
    if kubectl exec "$pod" -- bash -lc "setsid nohup bash $run_local </dev/null >/dev/null 2>&1 & echo STARTED \$!; sleep 1; ps -eo args | grep '[/]opt/conda/bin/torchrun --nnodes=64' | head -1" >>"$flog" 2>&1; then
      if grep -q 'torchrun --nnodes=64' "$flog"; then
        echo "fired r=$r"
        return 0
      fi
    fi
    sleep 1
  done
  echo "FAIL_FIRE r=$r"
  return 1
}
export -f fire_one
export JOB WORLD MASTER_PORT MASTER_ADDR NPROC nnodes AFS_OUT AFS_SCRIPTS out LOG_DIR
export HTTPS_PROXY HTTP_PROXY https_proxy http_proxy NO_PROXY no_proxy KUBECONFIG

# 只补未跑的 rank；默认全量 0..63
START_R="${START_R:-0}"
END_R="${END_R:-63}"
seq "$START_R" "$END_R" | xargs -P "$PARALLEL" -I{} bash -c 'fire_one "$@"' _ {}

alive=0
for r in $(seq 0 $((nnodes - 1))); do
  if [[ $r -eq 0 ]]; then pod=${JOB}-master-0; else pod=${JOB}-worker-$((r-1)); fi
  n=$(kubectl exec "$pod" -- bash -lc 'ps -eo args | grep -c "[/]opt/conda/bin/torchrun --nnodes=64" || true' 2>/dev/null || echo 0)
  [[ "${n:-0}" -ge 1 ]] && alive=$((alive+1))
done
echo "PARALLEL_FIRE_DONE alive=$alive/$nnodes port=$MASTER_PORT $(date -Iseconds)"
