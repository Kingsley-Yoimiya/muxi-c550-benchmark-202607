#!/usr/bin/env python3
"""跨机 P2P：串行一对 vs 多对并发 —— 用于区分链路坏 vs 交换机/fabric 拥塞。

world = nnodes（每节点 1 卡）。默认 pairs=(0,1),(2,3),... 全是跨节点。
输出 jsonl：phase=serial|concurrent, pair, bw_GBps, ok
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
    assert world % 2 == 0 and world >= 2
    local_rank = int(os.environ.get("LOCAL_RANK", 0))
    torch.cuda.set_device(local_rank)
    host = socket.gethostname()
    device = f"cuda:{local_rank}"

    pairs = [(i, i + 1) for i in range(0, world, 2)]
    n_elem = max(1, args.nbytes // 4)
    rows = []

    def barrier():
        torch.cuda.synchronize()
        dist.barrier()

    def run_active_pairs(active: list[tuple[int, int]], phase: str) -> None:
        send_t = recv_t = None
        role = None
        peer = None
        for src, dst in active:
            if rank == src:
                role, peer = "src", dst
                send_t = torch.full((n_elem,), float(src + 1), device=device, dtype=torch.float32)
            elif rank == dst:
                role, peer = "dst", src
                recv_t = torch.empty((n_elem,), device=device, dtype=torch.float32)

        barrier()
        # warmup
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

        if role in ("src", "dst"):
            # bidirectional one-way measured on each side; use elapsed/iters
            elapsed = (t1 - t0) / args.iters
            bw = (args.nbytes / elapsed) / 1e9  # GB/s
            ok = True
            if role == "dst" and recv_t is not None:
                ok = bool(torch.allclose(recv_t[:64], torch.full((64,), float(peer + 1), device=device), atol=0, rtol=0))
            pair = tuple(sorted([rank if role == "src" else peer, peer if role == "src" else rank]))
            # normalize pair as (src,dst) from active
            for s, d in active:
                if rank in (s, d):
                    pair = (s, d)
                    break
            row = {
                "record": "pair_bw",
                "phase": phase,
                "pair": f"{pair[0]}-{pair[1]}",
                "src": pair[0],
                "dst": pair[1],
                "rank": rank,
                "role": role,
                "host": host,
                "nbytes": args.nbytes,
                "world": world,
                "n_active_pairs": len(active),
                "bw_GBps": bw,
                "ok": ok,
            }
            rows.append(row)
            print(
                f"{phase} pair={pair[0]}-{pair[1]} role={role} "
                f"bw={bw:.3f} n_active={len(active)} ok={ok}",
                flush=True,
            )
        barrier()

    if rank == 0:
        print(f"congest_ab world={world} pairs={pairs} nbytes={args.nbytes}", flush=True)

    # Phase serial: one pair at a time
    for p in pairs:
        run_active_pairs([p], "serial")

    # Phase concurrent: all pairs together
    run_active_pairs(pairs, "concurrent")

    out = Path(f"{args.out}.rank{rank}.jsonl")
    with out.open("w") as f:
        for r in rows:
            f.write(json.dumps(r) + "\n")
    print(f"rank{rank} wrote {out} ({len(rows)} lines)", flush=True)


if __name__ == "__main__":
    main()
