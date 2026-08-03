#!/usr/bin/env python3
"""Incast A/B：多发送者 → 同一接收者。

serial: 发送者轮流发
concurrent: 全部同时发（经典交换机 incast / 拥塞场景）
每节点 1 卡。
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
    ap.add_argument("--warmup", type=int, default=3)
    ap.add_argument("--iters", type=int, default=20)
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
    root = 0
    senders = [i for i in range(world) if i != root]
    n_elem = max(1, args.nbytes // 4)
    rows = []

    def barrier():
        torch.cuda.synchronize()
        dist.barrier()

    def measure(phase: str, concurrent: bool) -> None:
        send_t = torch.full((n_elem,), float(rank + 1), device=device, dtype=torch.float32) if rank != root else None
        recvs = (
            [torch.empty((n_elem,), device=device, dtype=torch.float32) for _ in senders]
            if rank == root
            else None
        )
        barrier()
        for _ in range(args.warmup):
            if concurrent:
                reqs = []
                if rank == root:
                    for i, s in enumerate(senders):
                        reqs.append(dist.irecv(recvs[i], src=s))
                elif rank in senders:
                    reqs.append(dist.isend(send_t, dst=root))
                for q in reqs:
                    q.wait()
            else:
                for i, s in enumerate(senders):
                    if rank == root:
                        dist.irecv(recvs[i], src=s).wait()
                    elif rank == s:
                        dist.isend(send_t, dst=root).wait()
                    barrier()
        barrier()

        t0 = time.perf_counter()
        for _ in range(args.iters):
            if concurrent:
                reqs = []
                if rank == root:
                    for i, s in enumerate(senders):
                        reqs.append(dist.irecv(recvs[i], src=s))
                elif rank in senders:
                    reqs.append(dist.isend(send_t, dst=root))
                for q in reqs:
                    q.wait()
            else:
                for i, s in enumerate(senders):
                    if rank == root:
                        dist.irecv(recvs[i], src=s).wait()
                    elif rank == s:
                        dist.isend(send_t, dst=root).wait()
                    barrier()
        barrier()
        t1 = time.perf_counter()

        if rank == root:
            elapsed = (t1 - t0) / args.iters
            total_bytes = args.nbytes * len(senders)
            # aggregate ingress at root
            bw = (total_bytes / elapsed) / 1e9
            per = (args.nbytes / (elapsed / len(senders))) / 1e9 if not concurrent else (args.nbytes / elapsed) / 1e9
            row = {
                "record": "incast",
                "phase": phase,
                "rank": rank,
                "host": host,
                "world": world,
                "n_senders": len(senders),
                "nbytes_each": args.nbytes,
                "agg_bw_GBps": bw,
                "per_sender_bw_GBps": (args.nbytes * len(senders) / elapsed / len(senders)) / 1e9,
                "elapsed_s": elapsed,
                "ok": True,
            }
            # fix per_sender: for concurrent, each sender's one-way effective = nbytes/elapsed
            if concurrent:
                row["per_sender_bw_GBps"] = (args.nbytes / elapsed) / 1e9
            else:
                row["per_sender_bw_GBps"] = (args.nbytes / (elapsed / len(senders))) / 1e9
            rows.append(row)
            print(
                f"{phase} agg_bw={bw:.3f} per_sender={row['per_sender_bw_GBps']:.3f} "
                f"n_senders={len(senders)} elapsed={elapsed:.4f}",
                flush=True,
            )
        barrier()

    if rank == 0:
        print(f"incast_ab world={world} nbytes={args.nbytes}", flush=True)

    measure("serial", concurrent=False)
    measure("concurrent", concurrent=True)

    out = Path(f"{args.out}.rank{rank}.jsonl")
    with out.open("w") as f:
        for r in rows:
            f.write(json.dumps(r) + "\n")
    print(f"rank{rank} wrote {out}", flush=True)


if __name__ == "__main__":
    main()
