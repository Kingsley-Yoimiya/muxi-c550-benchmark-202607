# QP-ECMP 实验汇总 — qp-ecmp-pilot-20260724_152641

- 口径: **all_reduce**  world=16  repeats=1
- 主指标: bus_bw(GB/s)（跨 rep 中位）；尾延迟 p50/p99（ms，all_reduce=global_max 口径）

| QP | n_valid | rank_files | bus_bw(GB/s) 中位 | 最好 | p50(ms) | p99(ms) |
|---|---:|---:|---:|---:|---:|---:|
| default | 1 | 16/16 | 73.62 | 73.62 | 6.40 | 9.70 |
| 1 | 1 | 16/16 | 85.86 | 85.86 | 5.59 | 7.59 |
| 16 | 1 | 16/16 | 82.32 | 82.32 | 5.66 | 10.22 |

## ECMP 判据

**不支持 ECMP 极化**：带宽随 QP 几乎无变化（1.00×）。回到报告 §4 其它候选（大规模同步尾部 stall / rail-NIC 路径差异）。
