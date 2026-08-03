#!/usr/bin/env bash
# 一次性组装本交付包（从本机各落点拷贝，不修改源目录）
set -euo pipefail
ROOT="$(cd "$(dirname "$0")" && pwd)"
LW="$HOME/random-thing/project/lab-workspace"
MP="$HOME/Codespace/myportal"
LOGS="$HOME/random-thing/logs"
ATTIC="$MP/results/_attic/20260724-muxi-cleanup"

mkdir -p "$ROOT/reports/rounds" "$ROOT/reports/vendor" "$ROOT/data" "$ROOT/scripts/cluster" "$ROOT/scripts/probes" "$ROOT/docs"

# --- 报告 ---
cp "$LW/reports/rounds"/muxi_*.md "$ROOT/reports/rounds/" 2>/dev/null || true
cp "$LW/reports/rounds"/MUXI_*.md "$ROOT/reports/rounds/" 2>/dev/null || true
cp "$LW/reports/rounds"/METRIC_SEMANTICS_MUXI_*.md "$ROOT/reports/rounds/" 2>/dev/null || true
cp "$LW/reports/rounds"/COMPARE_ASCEND_MUXI_*.md "$ROOT/reports/rounds/" 2>/dev/null || true
cp "$LW/reports/rounds"/CAMPAIGN_FINAL_MUXI_*.md "$ROOT/reports/rounds/" 2>/dev/null || true
cp "$LW/reports/rounds"/FIGURE_PROVENANCE_MUXI_*.md "$ROOT/reports/rounds/" 2>/dev/null || true
cp "$LW/reports/rounds"/nccl_campaign_muxi_*.md "$ROOT/reports/rounds/" 2>/dev/null || true
cp "$LW/reports/rounds"/card_constitution_muxi_*.md "$ROOT/reports/rounds/" 2>/dev/null || true
cp "$LW/reports/rounds"/mfu_*muxi*.md "$ROOT/reports/rounds/" 2>/dev/null || true
cp "$LW/reports/rounds"/constitution_extra_muxi_*.md "$ROOT/reports/rounds/" 2>/dev/null || true
cp "$LW/reports/rounds/muxi_topo_20260711.json" "$ROOT/reports/rounds/" 2>/dev/null || true
cp "$MP/plans/vendor-stall-dialogue/MUXI-STALL-DISCUSSION-20260802.md" "$ROOT/reports/vendor/"
cp "$MP/docs/muxi/muxi_link_topology_bandwidth_report_20260717.md" "$ROOT/reports/rounds/" 2>/dev/null || true
cp "$LW/docs/MUXI_FABRIC_PROBE_RUNBOOK.md" "$ROOT/docs/"

# --- 通信带宽核心数据 (h3c, 2026-07-17) ---
for tag in \
  muxi-ib-rerun-20260717_103913 \
  muxi-p2p64-link-20260717_135927 \
  muxi-link-sample-20260717_135116 \
  muxi-ar64-info-20260717_140105 \
  muxi-congest-ab-20260717 \
  muxi-overnight512-20260716_222055 \
  muxi-nccl-campaign-20260711 \
  muxi-nccl-p2p-20260711_150700 \
  muxi-topo-20260711_150214 \
  muxi-ib-gate-20260712_083113; do
  if [[ -d "$LOGS/$tag" ]]; then
    rsync -a --exclude='*.lock' --exclude='*.pid' "$LOGS/$tag/" "$ROOT/data/$tag/"
  fi
done

# incast / ab 子目录（若单独存在）
for tag in \
  muxi-congest-ab16-20260717_143816 \
  muxi-congest-ab32-256M-20260717_143906 \
  muxi-incast8-20260717_144014 \
  muxi-incast16-20260717_144048; do
  if [[ -d "$LOGS/$tag" ]]; then
    rsync -a "$LOGS/$tag/" "$ROOT/data/$tag/"
  fi
done

# --- QP/ECMP 战役 (2026-07-24) ---
if [[ -d "$ATTIC/qp-ecmp-interim" ]]; then
  rsync -a "$ATTIC/qp-ecmp-interim/" "$ROOT/data/qp-ecmp-20260724/"
fi

# --- 单卡 stall (mohe-241, 2026-07-31) ---
if [[ -d "$MP/results/muxi-mohe" ]]; then
  rsync -a "$MP/results/muxi-mohe/" "$ROOT/data/stall-mohe-20260731/"
fi

# --- 脚本 ---
cp "$LW/scripts/cluster"/*muxi* "$ROOT/scripts/cluster/" 2>/dev/null || true
for f in nccl_torch_bench.py nccl_p2p_bench.py aggregate_qp_ecmp.py muxi_profiler_overhead_orch.py muxi_b1_scan_orch.py; do
  [[ -f "$LW/scripts/cluster/$f" ]] && cp "$LW/scripts/cluster/$f" "$ROOT/scripts/cluster/"
done
for f in incast_ab.py concurrent_pair_bw.py multi_gpu_ingress_ab.py; do
  src="$LOGS/muxi-congest-ab-20260717/$f"
  [[ -f "$src" ]] && cp "$src" "$ROOT/scripts/probes/"
done

echo "PACK_OK $(find "$ROOT" -type f | wc -l | tr -d ' ') files, $(du -sh "$ROOT" | cut -f1)"
