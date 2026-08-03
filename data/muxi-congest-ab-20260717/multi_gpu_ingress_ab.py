#!/usr/bin/env python3
"""多卡同时灌入同一节点：检验 4×RoCE 是否把总入口抬过单口 ~24GB/s。

布局：nnodes>=2, nproc=8。
边：node1 的 GPU i → node0 的 GPU i（i=0..7），共 8 条跨机流进同一台机器。
serial：一次只跑一条；concurrent：8 条同时跑。
只在 dst 侧记 bw；汇总 concurrent 的 sum(bw) 即节点入口聚合。
"""
from __future__ import annotations

import argparse
import json
import os
import socket
import time
from pathlib import Path


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--nbytes", type=int, default=16 * 1024**2)
    ap.add_argument("--warmup", type=int, default=5)
    ap.add_argument("--iters", type=int, default=30)
    ap.add_argument("--out", required=True)
    args = ap.parse_args()

    import torch
    import torch.distributed as dist

    dist.init_process_group(backend="nccl")
    try:
        _run(args)
    finally:
        if dist.is_initialized():
            try:
                torch.cuda.synchronize()
                dist.barrier()
            except Exception:
                pass
            try:
                dist.destroy_process_group()
            except Exception:
                pass


def _run(args: argparse.Namespace) -> None:
    import torch
    import torch.distributed as dist

    rank = dist.get_rank()
    world = dist.get_world_size()
    local_rank = int(os.environ.get("LOCAL_RANK", 0))
    torch.cuda.set_device(local_rank)
    host = socket.gethostname()
    device = f"cuda:{local_rank}"
    nproc = int(os.environ.get("LOCAL_WORLD_SIZE", 8))
    assert world >= 2 * nproc

    # edges: rank (nproc+i) -> i  for i in 0..nproc-1
    edges = [(nproc + i, i) for i in range(nproc)]
    n_elem = max(1, args.nbytes // 4)
    rows = []

    def barrier():
        torch.cuda.synchronize()
        dist.barrier()

    def run_edges(active, phase: str) -> None:
        role = peer = None
        send_t = recv_t = None
        my_edge = None
        for s, d in active:
            if rank == s:
                role, peer, my_edge = "src", d, (s, d)
                send_t = torch.full((n_elem,), float(s + 1), device=device, dtype=torch.float32)
            elif rank == d:
                role, peer, my_edge = "dst", s, (s, d)
                recv_t = torch.empty((n_elem,), device=device, dtype=torch.float32)
        barrier()
        for _ in range(args.warmup):
            if role == "src":
                dist.isend(send_t, dst=peer).wait()
            elif role == "dst":
                dist.irecv(recv_t, src=peer).wait()
        barrier()
        t0 = time.perf_counter()
        for _ in range(args.iters):
            if role == "src":
                dist.isend(send_t, dst=peer).wait()
            elif role == "dst":
                dist.irecv(recv_t, src=peer).wait()
        barrier()
        t1 = time.perf_counter()
        if role == "dst" and my_edge is not None:
            elapsed = (t1 - t0) / args.iters
            bw = (args.nbytes / elapsed) / 1e9
            row = {
                "record": "multi_gpu_ingress",
                "phase": phase,
                "edge": f"{my_edge[0]}->{my_edge[1]}",
                "src": my_edge[0],
                "dst": my_edge[1],
                "rank": rank,
                "host": host,
                "nbytes": args.nbytes,
                "n_active": len(active),
                "bw_GBps": bw,
                "ok": True,
            }
            rows.append(row)
            print(f"{phase} {row['edge']} bw={bw:.3f} n_active={len(active)}", flush=True)
        barrier()

    if rank == 0:
        print(f"multi_gpu_ingress world={world} edges={edges} nbytes={args.nbytes}", flush=True)

    for e in edges:
        run_edges([e], "serial")
    run_edges(edges, "concurrent")

    out = Path(f"{args.out}.rank{rank}.jsonl")
    with out.open("w") as f:
        for r in rows:
            f.write(json.dumps(r) + "\n")
    print(f"rank{rank} wrote {out} ({len(rows)} lines)", flush=True)


if __name__ == "__main__":
    main()
