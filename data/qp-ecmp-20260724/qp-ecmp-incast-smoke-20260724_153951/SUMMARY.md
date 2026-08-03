# QP-ECMP 实验汇总 — qp-ecmp-incast-smoke-20260724_153951

- 口径: **incast**  world=16  repeats=1
- 主指标: agg_bw(GB/s)（跨 rep 中位）；尾延迟 p50/p99（ms，all_reduce=global_max 口径）

| QP | n_valid | rank_files | agg_bw(GB/s) 中位 | 最好 | p50(ms) | p99(ms) |
|---|---:|---:|---:|---:|---:|---:|
| 1 | 1 | 16/16 | 39.24 | 39.24 | 6.31 | 7.15 |

## ECMP 判据

**不支持 ECMP 极化**：带宽随 QP 几乎无变化（1.00×）。回到报告 §4 其它候选（大规模同步尾部 stall / rail-NIC 路径差异）。
