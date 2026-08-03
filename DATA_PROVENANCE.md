# 数据出处对照表

报告章节 → 本仓 `data/` 路径 → 发射/分析脚本。便于讲稿与复核。

## 通信主战役（2026-07-17，`vc-c550-h3c-test`）

| 报告 / 章节 | 本仓数据 | 脚本 |
|---|---|---|
| AllReduce w8→w512 规模曲线 | `data/muxi-ib-rerun-20260717_103913/final_summary.txt`；完整 jsonl 见 AFS（README 缺口节） | `scripts/cluster/fire_nccl_scale_muxi.sh`、`fire_nccl_scale_muxi_jump.sh`、`nccl_torch_bench.py` |
| P2P64 跨机/机内 | `data/muxi-p2p64-link-20260717_135927/SUMMARY.txt` | `scripts/cluster/fire_nccl_p2p_muxi.sh`、`nccl_p2p_bench.py` |
| 链路抽样 ACTIVE/200G | `data/muxi-link-sample-20260717_135116/` | 报告 §2.1 `sample_nodes.sh`（同目录） |
| AR64 + MCCL INFO | `data/muxi-ar64-info-20260717_140105/SUMMARY.txt` | `fire_nccl_scale_muxi.sh` + `MCCL_DEBUG=INFO` |
| 不相交 pair vs incast | `data/muxi-congest-ab-20260717/*SUMMARY*.txt` | `scripts/probes/concurrent_pair_bw.py`、`incast_ab.py` |
| 主报告全文 | `reports/rounds/muxi_link_topology_bandwidth_report_20260717.md` | — |
| 拥塞证据包 | `reports/rounds/muxi_fabric_congestion_evidence_20260717.md` | — |

## Fabric Probe（2026-07-18～19）

| 报告 | 本仓 |
|---|---|
| W0–W4 各轮 | `reports/rounds/muxi_fabric_w{0,1,2,3,4}_*.md` |
| 最终交付 | `reports/rounds/muxi_fabric_final_20260719.md` |
| Runbook | `docs/MUXI_FABRIC_PROBE_RUNBOOK.md` |

Fabric 各轮原始 jsonl 体量大，多数在 AFS `muxi-fabric-*` 前缀；本仓保留报告与可复核摘要。

## QP / ECMP A/B（2026-07-24）

| 报告 | 本仓数据 | 脚本 |
|---|---|---|
| `muxi_qp_ecmp_probe_20260724.md` | `data/qp-ecmp-20260724/`（含 `qp-ecmp-ar256-*`、`qp-ecmp-ar512-*` rank jsonl） | `scripts/cluster/fire_qp_ecmp_muxi.sh`、`aggregate_qp_ecmp.py` |

## 早期 NCCL 战役（2026-07-11）

| 报告 | 本仓数据 |
|---|---|
| `muxi_nccl_scale_20260711.md`、`muxi_nccl_p2p_20260711.md` | `data/muxi-nccl-campaign-20260711/nccl-results/*.jsonl`、`p2p-results/*.jsonl` |
| `nccl_campaign_muxi_20260711.md` | 同上 + `data/muxi-nccl-p2p-20260711_150700/` |

## 单卡 Stall（2026-07-31，`vc-c550-mohe-241`）

| 报告 | 本仓数据 |
|---|---|
| `reports/vendor/MUXI-STALL-DISCUSSION-20260802.md` | `data/stall-mohe-20260731/muxi-card-stall-fast-*`、`muxi-card-stall-mid-*`（`events.jsonl`、`windows.jsonl`、`summary.json`） |
| 本地摘要 | `data/stall-mohe-20260731/REPORT-muxi-stall-prob-20260731.md` |

`stall_probe.py` 等探针脚本在测量时位于集群 AFS bundle，未单独拉回；复现逻辑见厂商稿 §2 内联 Python。

## 指标口径

见 `reports/rounds/METRIC_SEMANTICS_MUXI_20260711.md`：

- `bus_bw_GBps`：NCCL-tests 同构总线带宽（AllReduce × `2(n-1)/n`）
- P2P `bw_GBps`：`isend/irecv` 单向有效带宽
- incast `per_sender_bw_GBps`：多发送者共享接收端时各发送者带宽（≠ 汇总入口带宽）

## 重新打包

```bash
bash pack_repo.sh
```

从本机 `random-thing/logs`、`myportal/results` 刷新 `data/` 与 `reports/`（不覆盖 README / 本文件）。
