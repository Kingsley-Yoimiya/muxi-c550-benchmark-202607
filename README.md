# 沐曦 MetaX C550 通信与单卡 Stall 实测交付包（2026-07）

MetaX C550-PL 在浦江 Lab 两条集群线上的完整测试快照：**H3C 512 卡通信带宽**（AllReduce / P2P / incast / fabric probe / QP A/B）与 **Mohe 64 卡单卡 stall 概率**。

**主报告（通信）**：[`reports/rounds/muxi_link_topology_bandwidth_report_20260717.md`](reports/rounds/muxi_link_topology_bandwidth_report_20260717.md)  
**拥塞证据包**：[`reports/rounds/muxi_fabric_congestion_evidence_20260717.md`](reports/rounds/muxi_fabric_congestion_evidence_20260717.md)  
**Fabric 终判**：[`reports/rounds/muxi_fabric_final_20260719.md`](reports/rounds/muxi_fabric_final_20260719.md)  
**QP/ECMP A/B**：[`reports/rounds/muxi_qp_ecmp_probe_20260724.md`](reports/rounds/muxi_qp_ecmp_probe_20260724.md)  
**厂商 stall 对话稿**：[`reports/vendor/MUXI-STALL-DISCUSSION-20260802.md`](reports/vendor/MUXI-STALL-DISCUSSION-20260802.md)  
**数据←脚本对照**：[`DATA_PROVENANCE.md`](DATA_PROVENANCE.md)

不含 kubeconfig / SSH 私钥 / vault 密钥。

---

## 一句话结论

### 通信（`vc-c550-h3c-test`，64 节点 × 8 卡，RoCE xscale）

- **机内 AllReduce@256M** 中位 **~259 GB/s**；**第一次跨机（w16）即掉到 ~78 GB/s（30%）**；w512 只剩 **~7.6 GB/s（3%）**。
- **单跨机 P2P 流 ~24 GB/s** 正常；**不相交多对并发几乎不掉**；**incast（多发送者→同一接收者）人均掉到 1.6–3.5 GB/s**。
- 静态口 64/64 ACTIVE、200 Gb/s；MCCL 走 `xscale_*/RoCE` + GDRDMA。瓶颈形态指向 **fabric 汇聚拥塞**，而非少数坏口。
- **加 QP（`MCCL_IB_QPS_PER_CONNECTION`）未改善带宽，反而更差**——与 ECMP 极化主因假设方向相反；大规模尾部 stall 更可疑。

### 单卡 stall（`vc-c550-mohe-241`，64 卡 × 1h）

- 最小探针（512×512 matmul + `cuda.synchronize`）：λ ≈ **0.0104 次/卡/分**，宽度 **200–272 ms**，无 ≥300 ms 事件。
- 与 NVIDIA 同口径对照约 **1.7×**，但都不是秒级硬停顿。

---

## 目录

```text
DATA_PROVENANCE.md     报告章节 ↔ 数据目录 ↔ 脚本
reports/
  rounds/              各轮 markdown 报告（通信 / fabric / QP / 早期 NCCL）
  vendor/              厂商对话稿（stall 主线 + §8 通信附记）
data/
  muxi-ib-rerun-*      AllReduce w8→w512 规模曲线（摘要 + 点火日志）
  muxi-p2p64-*         64 节点 P2P 矩阵摘要
  muxi-congest-ab-*    不相交 pair 并发 vs incast 对照
  qp-ecmp-20260724/    QP per-connection A/B 原始 rank jsonl
  stall-mohe-20260731/ 单卡 stall events/windows/summary
  muxi-nccl-campaign-* 早期 07-11 NCCL scale + P2P jsonl
scripts/
  cluster/             fire_nccl_scale_muxi*.sh、nccl_torch_bench.py 等
  probes/              incast_ab.py、concurrent_pair_bw.py
docs/                  MUXI_FABRIC_PROBE_RUNBOOK.md
```

---

## 已知缺口（诚实标注）

以下产物在测量时写在集群 AFS，**本机未全量拉回**；报告中引用的路径供对照：

```text
/afs-a3-weight-share/yinjinrun.p/results/muxi-ib-rerun-20260717_103913/scale_*.jsonl
/afs-a3-weight-share/yinjinrun.p/results/muxi-p2p64-link-20260717_135927/p2p_64.jsonl
/afs-a3-weight-share/yinjinrun.p/results/muxi-incast8-20260717_144014/
/afs-a3-weight-share/yinjinrun.p/results/muxi-incast16-20260717_144048/
```

本仓 `data/muxi-ib-rerun-20260717_103913/final_summary.txt` 等摘要文件与报告表格一致。若需完整 per-rank jsonl，需从 AFS 补拉后追加 commit。

---

## 复现入口（通信）

```bash
# 工作目录需有 lab-workspace 集群脚本；本仓 scripts/cluster/ 为 2026-07 快照
export KUBECONFIG=~/.kube/config-vc-c550-h3c-test.yaml
source scripts/cluster/muxi.env
bash scripts/cluster/fire_nccl_scale_muxi.sh 64 <port>
python3 scripts/cluster/nccl_torch_bench.py --help
python3 scripts/probes/incast_ab.py --help
```

集群身份、跳板与 AFS 写盘规则见原 myportal 工作流文档（本仓不含密钥）。

---

## 许可

研究数据与脚本快照，供合作方复现结论与交叉验证。
