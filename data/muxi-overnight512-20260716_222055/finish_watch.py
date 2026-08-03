#!/usr/bin/env python3
import os, subprocess, time, re, sys
from pathlib import Path

LOG = Path(__file__).resolve().parent
JOB = "yinjinrun-cs512-20260716-221823"
LW = Path("/Users/yinjinrun/random-thing/project/lab-workspace")
AFS_C = "/afs-a3-weight-share/yinjinrun.p/results/card_screen-20260716_222055-muxi-constitution512"
AFS_COMM = "/afs-a3-weight-share/yinjinrun.p/results/muxi-ib-gate-20260716_222055"
DEST = Path("/Users/yinjinrun/Codespace/myportal/results/muxi-h3c/20260716_222055-overnight512")
logf = LOG / "finish.log"

def log(msg):
    line = time.strftime("[%Y-%m-%d %H:%M:%S] ") + msg
    print(line, flush=True)
    with logf.open("a") as f:
        f.write(line + "\n")

def bash(cmd, timeout=120):
    env = os.environ.copy()
    env.update({
        "CLUSTER_JOB_OVERRIDE": JOB,
        "CLUSTER_N_WORKERS": "63",
        "HTTPS_PROXY": "http://127.0.0.1:7897",
        "HTTP_PROXY": "http://127.0.0.1:7897",
        "NO_PROXY": "127.0.0.1,localhost",
        "KUBECONFIG": str(Path.home() / ".kube/config-vc-c550-h3c-test.yaml"),
    })
    full = f"cd {LW} && source scripts/cluster/muxi.env && source scripts/cluster/job_helpers.sh && set +e && {cmd}"
    r = subprocess.run(["bash", "-lc", full], capture_output=True, text=True, timeout=timeout, env=env)
    return r.returncode, (r.stdout or "") + (r.stderr or "")

log("finish_watch start")
for i in range(1, 201):
    rc, out = bash(
        f'cluster_pod_exec "$CLUSTER_POD" "d=\\$(ls -1 {AFS_C}/*.done 2>/dev/null | wc -l | tr -d \\" \\"); '
        f'j=\\$(ls -1 {AFS_C}/constitution512.*.jsonl 2>/dev/null | wc -l | tr -d \\" \\"); echo DONE=\\$d JSONL=\\$j"',
        timeout=60,
    )
    st = out.strip().splitlines()[-1] if out.strip() else "EMPTY"
    log(f"constit[{i}] rc={rc} {st}")
    m = re.search(r"DONE=(\d+).*JSONL=(\d+)", st)
    if m and (int(m.group(1)) >= 60 or int(m.group(2)) >= 60):
        log("constitution coverage ok")
        break
    time.sleep(120)
else:
    log("constitution wait timeout — continue anyway")

log("aggregate constitution")
bash(
    f'cluster_pod_exec "$CLUSTER_POD" "cd $AFS_CS && python - <<\'PY\'\n'
    f'from card_screen.cluster.aggregate import aggregate\n'
    f's=aggregate(\\"{AFS_C}/constitution512.jsonl\\", slow_frac=0.2)\n'
    f'print(\\"n_cards\\", s.get(\\"n_cards\\"))\n'
    f'print(\\"summary\\", s.get(\\"summary\\"))\n'
    f'PY"',
    timeout=600,
)

# scale
log("scale campaign")
rc, out = bash('kubectl get pod ${CLUSTER_JOB}-master-0 -o jsonpath="{.status.podIP}"', timeout=30)
master_ip = out.strip().splitlines()[-1] if out.strip() else ""
log(f"MASTER_IP={master_ip}")
port = 29650
for world in (32, 64, 128, 256, 512):
    nnodes = world // 8
    log(f"FIRE {world}")
    bash(
        f'export MASTER_ADDR={master_ip} AFS_OUT={AFS_COMM} LOG_DIR={LOG}/comm; '
        f'cluster_pod_exec "$CLUSTER_POD" "rm -f {AFS_COMM}/scale_{world}.node_*.done {AFS_COMM}/scale_{world}.node_*.fail"; '
        f'./scripts/cluster/fire_nccl_scale_muxi.sh {world} {port}',
        timeout=600,
    )
    ok = False
    for i in range(90):
        rc, out = bash(
            f'cluster_pod_exec "$CLUSTER_POD" "'
            f'ok=0; fail=0; miss=0; '
            f'for r in \\$(seq 0 {nnodes-1}); do '
            f'if [[ -f {AFS_COMM}/scale_{world}.node_\\$r.done ]]; then ok=\\$((ok+1)); '
            f'elif [[ -f {AFS_COMM}/scale_{world}.node_\\$r.fail ]]; then fail=\\$((fail+1)); '
            f'else miss=\\$((miss+1)); fi; done; echo OK=\\$ok FAIL=\\$fail MISS=\\$miss"',
            timeout=60,
        )
        st = out.strip().splitlines()[-1] if out.strip() else ""
        log(f"w{world}[{i}] {st}")
        if st == f"OK={nnodes} FAIL=0 MISS=0":
            ok = True
            break
        if "FAIL=" in st and "FAIL=0" not in st:
            break
        time.sleep(20)
    if not ok:
        log(f"STOP_SCALE {world}")
        break
    port += 1

log("pull")
DEST.mkdir(parents=True, exist_ok=True)
for name, afs in [
    ("smoke_durable", "/afs-a3-weight-share/yinjinrun.p/results/card_screen-20260716_222055-muxi-smoke512"),
    ("sentinel_durable", "/afs-a3-weight-share/yinjinrun.p/results/card_screen-20260716_222055-muxi-sentinel512"),
    ("constitution_durable", AFS_C),
    ("comm", AFS_COMM),
]:
    d = DEST / name
    d.mkdir(parents=True, exist_ok=True)
    tar = Path(f"/tmp/pull_{name}.tar")
    bash(
        f'cluster_pod_exec_i "$CLUSTER_POD" "tar -C {afs} -cf - --exclude=\'*.run.log\' ." > {tar}',
        timeout=600,
    )
    subprocess.run(["tar", "-xf", str(tar), "-C", str(d)], check=False)

(LOG / "FINISH_DONE").write_text(time.strftime("%Y-%m-%dT%H:%M:%S\n"))
log("FINISH_DONE")
