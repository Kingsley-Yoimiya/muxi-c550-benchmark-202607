#!/usr/bin/env bash
# 逐节点点火 w512；单节点失败不中断，可续跑
set -uo pipefail
export HTTPS_PROXY=http://127.0.0.1:7897 HTTP_PROXY=http://127.0.0.1:7897
export NO_PROXY=127.0.0.1,localhost no_proxy=$NO_PROXY
export KUBECONFIG="${KUBECONFIG:-$HOME/.kube/config-vc-c550-h3c-test.yaml}"
export CLUSTER_JOB_OVERRIDE=yinjinrun-cs512-20260716-221823
export CLUSTER_N_WORKERS=63
cd /Users/yinjinrun/random-thing/project/lab-workspace
source scripts/cluster/muxi.env
source scripts/cluster/job_helpers.sh
export CLUSTER_POD=${CLUSTER_JOB}-master-0
export MASTER_ADDR=$(kubectl get pod ${CLUSTER_POD} -o jsonpath='{.status.podIP}')
export AFS_OUT=/afs-a3-weight-share/yinjinrun.p/results/muxi-ib-rerun-20260717_103913
export LOG_DIR=/Users/yinjinrun/random-thing/logs/muxi-ib-rerun-20260717_103913/comm
mkdir -p "$LOG_DIR"

WORLD=512
MASTER_PORT="${1:-29773}"
NPROC=8
nnodes=64
JOB=$CLUSTER_JOB
AFS_SCRIPTS=/afs-a3-weight-share/yinjinrun.p/lab-workspace/scripts/cluster
out="$AFS_OUT/scale_${WORLD}.jsonl"

echo "DURABLE_FIRE world=$WORLD port=$MASTER_PORT master=$MASTER_ADDR $(date -Iseconds)"

# ensure bench on AFS
kubectl exec "$CLUSTER_POD" -- bash -lc "mkdir -p '$AFS_SCRIPTS' '$AFS_OUT'" || true
kubectl exec -i "$CLUSTER_POD" -- bash -c "cat > $AFS_SCRIPTS/nccl_torch_bench.py" \
  < scripts/cluster/nccl_torch_bench.py || true

POD_NODES=("${JOB}-master-0")
for i in $(seq 0 62); do POD_NODES+=("${JOB}-worker-${i}"); done

for r in $(seq 0 $((nnodes - 1))); do
  pod="${POD_NODES[$r]}"
  donef="$AFS_OUT/scale_${WORLD}.node_${r}.done"
  failf="$AFS_OUT/scale_${WORLD}.node_${r}.fail"
  rlog="$AFS_OUT/scale_${WORLD}.node_${r}.log"
  run_local="/tmp/run_nccl_scale_${WORLD}_node_${r}.sh"
  flog="$LOG_DIR/scale${WORLD}_noderank${r}.fire.log"

  # skip if already running torchrun for this world
  running=$(kubectl exec "$pod" -- bash -lc 'ps -eo args | grep -c "[/]opt/conda/bin/torchrun --nnodes=64" || true' 2>/dev/null || echo 0)
  if [[ "${running:-0}" -ge 1 ]]; then
    echo "skip r=$r already running"
    continue
  fi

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

  ok=0
  for attempt in 1 2 3; do
    printf '%s\n' "$run_body" | kubectl exec -i "$pod" -- bash -c "cat > $run_local && chmod +x $run_local && wc -c $run_local" >"$flog" 2>&1 || true
    if kubectl exec "$pod" -- bash -lc "setsid nohup bash $run_local </dev/null >/dev/null 2>&1 & echo STARTED \$!; sleep 1; ps -eo args | grep '[/]opt/conda/bin/torchrun --nnodes=64' | head -1" >>"$flog" 2>&1; then
      if grep -q 'torchrun --nnodes=64' "$flog"; then ok=1; break; fi
    fi
    echo "retry r=$r attempt=$attempt" >>"$flog"
    sleep 2
  done
  if [[ $ok -eq 1 ]]; then
    echo "fired r=$r pod=$pod"
  else
    echo "FAIL_FIRE r=$r pod=$pod (see $flog)"
  fi
done

alive=0
for r in $(seq 0 $((nnodes - 1))); do
  pod="${POD_NODES[$r]}"
  n=$(kubectl exec "$pod" -- bash -lc 'ps -eo args | grep -c "[/]opt/conda/bin/torchrun --nnodes=64" || true' 2>/dev/null || echo 0)
  [[ "${n:-0}" -ge 1 ]] && alive=$((alive+1))
done
echo "DURABLE_FIRE_DONE alive=$alive/$nnodes port=$MASTER_PORT $(date -Iseconds)"
