import ctypes as c, sys, json, time, subprocess, statistics
from pathlib import Path

lib = c.CDLL("/usr/lib/libproc.dylib")


def kids(pid):
    b = (c.c_int * 64)()
    lib.proc_listchildpids(pid, b, c.sizeof(b))
    return [x for x in b if x > 0]


def info(pid):
    v = (c.c_uint64 * 20)()
    if lib.proc_pid_rusage(pid, 2, c.byref(v)) != 0:
        return None
    return [(v[2] + v[3]) / 1e9, v[9] / 1048576]


def walk(pid):
    yield pid
    for x in kids(pid):
        yield from walk(x)


def label(pid):
    line = subprocess.run(
        ["ps", "-ww", "-o", "command=", "-p", str(pid)], capture_output=True, text=True
    ).stdout.strip()
    if "app/voz.yaml" in line:
        return "Lola"
    if "stt.py" in line:
        return "Whisper Small"
    if "lm.py" in line:
        return "Qwen"
    if "piloto.py" in line:
        return "Silero + coordinador"
    if "resource_tracker" in line:
        return "auxiliar"
    return "lanzador"


path = Path(sys.argv[1])
start = time.monotonic()
p = subprocess.Popen([sys.argv[2]], stdout=subprocess.PIPE, text=True)
counts = {}
buf = (c.c_int32 * 8192)()


def monitor(pid):
    n = lib.proc_pidinfo(pid, 1, 0, buf, c.sizeof(buf))
    row = counts.setdefault(pid, [0, 0, 0])
    if n <= 0 or n >= c.sizeof(buf) or n % 8:
        row[2] += 1
        return
    row[0] += 1
    row[1] += sum(buf[i] == 2 for i in range(1, n // 4, 2))


records = {}
samples = []
sockets = []
nextcheck = 7
while p.poll() is None:
    t = time.monotonic() - start
    mem = 0
    active = []
    for pid in list(walk(p.pid)):
        monitor(pid)
        pair = info(pid)
        if not pair:
            continue
        if pid not in records:
            records[pid] = [label(pid), 0, 0]
        entry = records[pid]
        entry[1] = max(entry[1], pair[0])
        entry[2] = max(entry[2], pair[1])
        mem += pair[1]
        active.append(pid)
    samples.append([round(t, 2), round(mem, 2), round(sum(v[1] for v in records.values()), 3)])
    if t >= nextcheck and active:
        r = subprocess.run(
            ["lsof", "-nP", "-a", "-p", ",".join(map(str, active)), "-i", "-Fn"],
            capture_output=True,
            text=True,
        )
        sockets.append(
            [round(t), r.returncode, r.stdout.count("nTCP"), bool(r.stdout), bool(r.stderr)]
        )
        nextcheck += 11
    time.sleep(0.015)
duration = time.monotonic() - start
if p.returncode:
    raise SystemExit(p.returncode)
answer = json.loads(p.stdout.read())
rows = answer["rows"]
assert answer["removed"] and len(rows) == 24
report = dict(
    fd=list(counts.values()),
    seconds=round(duration, 2),
    mem=round(max(x[1] for x in samples), 1),
    cpu=round(samples[-1][2], 2),
    median=statistics.median(r["delay"] for r in rows),
    fast=sum(x["delay"] < 1 for x in rows),
    errors=[],
    cuts=[r["cut_end"] for r in rows if r["cut_end"]],
    parts=list(records.values()),
    sockets=sockets,
)
v = (c.c_uint32 * 2)()
c.CDLL(None).mach_timebase_info(c.byref(v))
report["cpu"] = sum(x[1] for x in records.values()) * v[0] / v[1]
if "replay" in answer:
    import runpy

    report["errors"] = runpy.run_path("tests/funcional.py")["verificar"](rows)
    print("Fallos de contenido", report["errors"])
    assert all(
        0 < r["partial_samples"] < r["control_samples"] and r["cancel_ms"] >= 0
        for r in [answer["replay"]] + [r for r in rows if r["cut_end"]]
    )
report["muestras"] = len(samples)
report["max_interval"] = max(b[0] - a[0] for a, b in zip(samples, samples[1:]))
report["cpu_por_proceso"] = [(a, round(b * v[0] / v[1], 3)) for a, b, _ in records.values()]
print("Pico MiB", report["mem"], "CPU s", sum(x[1] for x in records.values()) * v[0] / v[1])
# Stored record counters use nanoseconds-scaled mach ticks.
path.with_suffix(".json").write_text(
    json.dumps(dict(report=report, samples=samples, answer=answer))
)

if not sockets or any(rc != 1 or tcp or out or err for t, rc, tcp, out, err in sockets):
    raise SystemExit("Revisar barridos IP")
if not counts or any(v[1] for v in counts.values()):
    raise SystemExit("Revisar descriptores")
if report["errors"] or len(report["cuts"]) != 4:
    raise SystemExit("Revisar regresión")
