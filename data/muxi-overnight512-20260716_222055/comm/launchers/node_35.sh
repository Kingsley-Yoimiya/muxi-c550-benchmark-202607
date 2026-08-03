#!/usr/bin/env bash
export PATH="/opt/conda/bin:${PATH:-/usr/bin}"
export PYTHONUNBUFFERED=1
# 沐曦多机：强制 eth0 做 NCCL/MCCL socket；IB/RoCE 用 xscale（verbs 可见；mlx5 无 ibv）
export NCCL_SOCKET_IFNAME=eth0
export MCCL_SOCKET_IFNAME=eth0
export GLOO_SOCKET_IFNAME=eth0
# 线上 muxi-128node：xscale_0..3 + GID=5 + VSWITCH（历史 GID=4 跨机失败）
export NCCL_IB_HCA=xscale_0,xscale_1,xscale_2,xscale_3
export MCCL_IB_HCA=xscale_0,xscale_1,xscale_2,xscale_3
export NCCL_DEBUG=WARN
export MCCL_DEBUG=WARN
export FORCE_ACTIVE_WAIT=2
export NCCL_IB_GID_INDEX=5
export MCCL_IB_GID_INDEX=5
export MCCL_IB_TC=128
export MCCL_ENABLE_VSWITCH=1
export MCCL_PCIE_BUFFER_MODE=0
RUN_ID='muxi-ib-gate-20260716_222055'
NODE_RANK='35'
atomic_marker() {
  path="$1"; shift
  tmp="${path}.tmp.$$"
  printf '%s\n' "$@" >"$tmp"
  mv -f "$tmp" "$path"
}
# 将本机调用时的可选 env 固化进脚本（setsid 不会继承操作机 export）




rm -f '/afs-a3-weight-share/yinjinrun.p/results/muxi-ib-gate-20260716_222055/scale_512.node_35.started' '/afs-a3-weight-share/yinjinrun.p/results/muxi-ib-gate-20260716_222055/scale_512.node_35.done' '/afs-a3-weight-share/yinjinrun.p/results/muxi-ib-gate-20260716_222055/scale_512.node_35.fail'
atomic_marker '/afs-a3-weight-share/yinjinrun.p/results/muxi-ib-gate-20260716_222055/scale_512.node_35.started'   "RUN_ID=$RUN_ID" "NODE_RANK=$NODE_RANK" "PID=$$" "STARTED_AT=$(date -Iseconds)"
cp -f '/afs-a3-weight-share/yinjinrun.p/results/muxi-ib-gate-20260716_222055/code/nccl_torch_bench.py' /tmp/nccl_torch_bench.py
cp -f '/afs-a3-weight-share/yinjinrun.p/results/muxi-ib-gate-20260716_222055/code/nccl_torch_bench_metrics.py' /tmp/nccl_torch_bench_metrics.py
/opt/conda/bin/torchrun --nnodes=64 --node_rank=35 --nproc_per_node=8   --master_addr=10.120.19.4 --master_port=29654   /tmp/nccl_torch_bench.py --ops 'all_reduce,all_gather,reduce_scatter,broadcast' --sizes '1M,16M,64M,256M'   --warmup '5' --iters '20' --out '/afs-a3-weight-share/yinjinrun.p/results/muxi-ib-gate-20260716_222055/scale_512.jsonl'   >'/afs-a3-weight-share/yinjinrun.p/results/muxi-ib-gate-20260716_222055/scale_512.node_35.log' 2>&1
ec=$?
if [[ $ec -eq 0 ]]; then
  atomic_marker '/afs-a3-weight-share/yinjinrun.p/results/muxi-ib-gate-20260716_222055/scale_512.node_35.done'     "RUN_ID=$RUN_ID" "NODE_RANK=$NODE_RANK" "RC=0" "ENDED_AT=$(date -Iseconds)"
else
  atomic_marker '/afs-a3-weight-share/yinjinrun.p/results/muxi-ib-gate-20260716_222055/scale_512.node_35.fail'     "RUN_ID=$RUN_ID" "NODE_RANK=$NODE_RANK" "RC=$ec" "ENDED_AT=$(date -Iseconds)"
fi
exit $ec
