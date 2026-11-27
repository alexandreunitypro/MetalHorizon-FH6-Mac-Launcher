#!/usr/bin/env python3
"""Blackwell Probe: a deep recorder of everything around Forza Horizon 6 while it plays, to find why the game shows
"Débit limité" (streaming throttled). Runs beside the game, without root, reads only, injects nothing.

    python3 tools/blackwell-probe/probe.py start            # waits for the game, records until it quits
    python3 tools/blackwell-probe/probe.py mark "débit"     # from another Terminal tab, when the message shows
    python3 tools/blackwell-probe/probe.py report [folder]  # the report of the last (or a given) recording

Writes ~/Library/Logs/MetalHorizon/probe/<time>/: timeline.jsonl (one line per tick), stacks/ (the game's call
stacks), marks.jsonl, report.md, and a zip of it all, with the Mac's user name taken out. The 100 measurements are
listed in MEASUREMENTS below; each line of the timeline says which ones it holds.
"""
import ctypes, ctypes.util, glob, json, os, re, shutil, signal, subprocess, sys, time, zipfile

HOME = os.path.expanduser("~")
USER = os.path.basename(HOME)
ROOT = os.path.join(HOME, "Library/Logs/MetalHorizon/probe")
GAME = os.environ.get("PROBE_PROCESS", "forzahorizon6.exe").lower()

MEASUREMENTS = """
1 game process found (not xodus) | 2 thread count | 3 CPU per thread, top 15 | 4 thread states (R S U T I)
5 threads in uninterruptible (disk) wait | 6 total CPU % | 7 user CPU % | 8 system CPU % | 9 resident memory
10 virtual size | 11 physical footprint | 12 peak footprint | 13 page-ins | 14 disk bytes read /s
15 disk bytes written /s | 16 logical writes /s | 17 instructions /s | 18 cycles /s | 19 IPC | 20 energy /s
21 interrupt wakeups /s | 22 timer (idle) wakeups /s | 23 context switches /s | 24 Mach messages sent /s
25 Mach messages received /s | 26 BSD syscalls /s | 27 Mach syscalls /s | 28 faults /s | 29 copy-on-write faults /s
30 Mach ports | 31 open files | 32 game archives open | 33 network connections | 34 priority
35 wineserver CPU | 36 wineserver threads | 37 wineserver memory | 38 xodus-service CPU | 39 xodus-service memory
40 other Wine processes CPU | 41 MetalHorizon app CPU
42 GPU device utilization | 43 GPU renderer utilization | 44 GPU tiler utilization | 45 GPU memory in use
46 GPU memory allocated | 47 GPU recoveries | 48 every other GPU counter
49 free memory | 50 active | 51 inactive | 52 wired | 53 compressed | 54 swap used | 55 page-ins /s
56 page-outs /s | 57 swap-ins /s | 58 swap-outs /s | 59 compressions /s | 60 decompressions /s | 61 memory pressure level
62 purgeable
63 disk KB per transfer | 64 disk transfers /s | 65 disk MB/s | 66 free space on the game's volume
67 read latency of a game archive (1 MB, uncached, every 10 s) | 68 game volume type | 69 Spotlight indexing CPU
70 Time Machine running | 71 the 5 busiest processes on the Mac
72 thermal pressure | 73 CPU speed limit | 74 power source | 75 Low Power Mode | 76 battery % | 77 uptime
78 load average 1/5/15
79 display refresh rate | 80 display resolution | 81 game log warnings and errors /tick | 82 vkd3d warnings
83 Wine errors | 84 macOS log errors for the game | 85 new crash reports
86 the game's call stacks every 45 s | 87 what the threads wait on | 88 threads in file I/O | 89 threads waiting on
wineserver | 90 threads waiting on the GPU
91 manual marks | 92 detection: disk read stall | 93 detection: GPU above 95 % | 94 detection: memory pressure
95 detection: many threads in disk wait | 96 timeline | 97 report with min, mean, max, p95 | 98 ±10 s around each mark
99 user name taken out | 100 zip of the recording
"""


def run(cmd, timeout=10):
    try:
        return subprocess.run(cmd, capture_output=True, text=True, timeout=timeout, errors="replace").stdout
    except Exception:
        return ""


def redact(text):
    return text.replace("/Users/" + USER, "/Users/<user>").replace("\\Users\\" + USER, "\\Users\\<user>")


# --- libproc: the game's own counters (rusage v4), no root ---------------------------------------------------
libproc = ctypes.CDLL(ctypes.util.find_library("proc") or "/usr/lib/libproc.dylib")
libc = ctypes.CDLL(ctypes.util.find_library("c"))


class RusageV4(ctypes.Structure):
    _fields_ = [("uuid", ctypes.c_uint8 * 16)] + [(n, ctypes.c_uint64) for n in (
        "user_time", "system_time", "pkg_idle_wkups", "interrupt_wkups", "pageins", "wired_size", "resident_size",
        "phys_footprint", "proc_start_abstime", "proc_exit_abstime", "child_user_time", "child_system_time",
        "child_pkg_idle_wkups", "child_interrupt_wkups", "child_pageins", "child_elapsed_abstime", "diskio_bytesread",
        "diskio_byteswritten", "cpu_time_qos_default", "cpu_time_qos_maintenance", "cpu_time_qos_background",
        "cpu_time_qos_utility", "cpu_time_qos_legacy", "cpu_time_qos_user_initiated", "cpu_time_qos_user_interactive",
        "billed_system_time", "serviced_system_time", "logical_writes", "lifetime_max_phys_footprint", "instructions",
        "cycles", "billed_energy", "serviced_energy", "interval_max_phys_footprint", "runnable_time")]


class Timebase(ctypes.Structure):
    _fields_ = [("numer", ctypes.c_uint32), ("denom", ctypes.c_uint32)]


_tb = Timebase()
libc.mach_timebase_info(ctypes.byref(_tb))
TICK_NS = _tb.numer / _tb.denom


def rusage(pid):
    r = RusageV4()
    if libproc.proc_pid_rusage(pid, 4, ctypes.byref(r)) != 0:
        return None
    return {f[0]: getattr(r, f[0]) for f in RusageV4._fields_[1:]}


def game_pid():
    best = None
    for line in run(["ps", "-axo", "pid=,args="]).splitlines():
        parts = line.strip().split(None, 1)
        if len(parts) == 2 and GAME in parts[1].lower() and "xodus" not in parts[1].lower() and "probe.py" not in parts[1]:
            pid = int(parts[0])
            n = len(run(["ps", "-M", "-p", str(pid)]).splitlines())
            if not best or n > best[1]:
                best = (pid, n)
    return best[0] if best and best[1] > 20 else None


def pids_named(fragment):
    return [int(l.split()[0]) for l in run(["ps", "-axo", "pid=,args="]).splitlines()
            if fragment in l and "probe.py" not in l]


def threads(pid):
    """ps -M: one row per thread: state and CPU %."""
    rows = run(["ps", "-M", "-p", str(pid)]).splitlines()[1:]
    states, cpus = {}, []
    for r in rows:
        f = r.split()
        # USER PID TT %CPU STAT PRI STIME UTIME COMMAND (the first row carries the pid; the others start at TT)
        try:
            if len(f) >= 9 and f[1].isdigit():
                cpu, stat = float(f[3]), f[4]
            else:
                cpu, stat = float(f[1]), f[2]
        except (ValueError, IndexError):
            continue
        states[stat[0]] = states.get(stat[0], 0) + 1
        cpus.append(cpu)
    cpus.sort(reverse=True)
    return {"count": len(cpus), "states": states, "disk_wait": states.get("U", 0), "top": cpus[:15]}


class TaskInfo(ctypes.Structure):
    _fields_ = [(n, ctypes.c_uint64) for n in ("virtual_size", "resident_size", "total_user", "total_system",
                                                 "threads_user", "threads_system")] + \
               [(n, ctypes.c_int32) for n in ("policy", "faults", "pageins", "cow_faults", "messages_sent",
                                               "messages_received", "syscalls_mach", "syscalls_unix", "csw",
                                               "threadnum", "numrunning", "priority")]


def task_info(pid):
    """proc_pidinfo(PROC_PIDTASKINFO): context switches, Mach messages, syscalls, faults, threads running."""
    t = TaskInfo()
    if libproc.proc_pidinfo(pid, 4, 0, ctypes.byref(t), ctypes.sizeof(t)) != ctypes.sizeof(t):
        return {}
    return {f[0]: getattr(t, f[0]) for f in TaskInfo._fields_}


def top_pid(pid, prev=None, seconds=0.0):
    cur = task_info(pid)
    out = {"threads_running": cur.get("numrunning"), "priority": cur.get("priority"), "_raw": cur}
    for key, name in (("csw", "csw"), ("messages_sent", "msgsent"), ("messages_received", "msgrecv"),
                      ("syscalls_unix", "sysbsd"), ("syscalls_mach", "sysmach"), ("faults", "faults"),
                      ("cow_faults", "cow")):
        if prev and seconds > 0 and key in prev and key in cur:
            out[name] = round((cur[key] - prev[key]) / seconds, 1)
    return out


def proc_cpu_mem(pid):
    f = run(["ps", "-o", "pcpu=,rss=,vsz=,pri=", "-p", str(pid)]).split()
    return {"cpu": float(f[0]), "rss_kb": int(f[1]), "vsz_kb": int(f[2]), "pri": f[3]} if len(f) >= 4 else {}


def gpu():
    out = run(["ioreg", "-r", "-d", "1", "-w", "0", "-c", "IOAccelerator"])
    m = re.search(r'"PerformanceStatistics" = \{(.*?)\}', out)
    stats = {}
    if m:
        for k, v in re.findall(r'"([^"]+)"=(\d+)', m.group(1)):
            stats[k] = int(v)
    return stats


def vm():
    out = run(["vm_stat"])
    page = int(re.search(r"page size of (\d+)", out).group(1)) if "page size" in out else 16384
    v = {}
    for k, n in re.findall(r"^(.+?):\s+(\d+)\.", out, re.M):
        v[k.strip().lower().replace(" ", "_").replace('"', "")] = int(n)
    v["page_size"] = page
    swap = run(["sysctl", "-n", "vm.swapusage"])
    m = re.search(r"used = ([\d.]+)M", swap)
    v["swap_used_mb"] = float(m.group(1)) if m else None
    v["pressure_level"] = run(["sysctl", "-n", "kern.memorystatus_vm_pressure_level"]).strip()
    return v


def disk():
    out = run(["iostat", "-d", "-c", "2", "-w", "1"], timeout=6).splitlines()
    if len(out) < 3:
        return {}
    names = out[0].split()
    vals = out[-1].split()
    d = {}
    for i, n in enumerate(names):
        try:
            d[n] = {"kb_per_t": float(vals[i * 3]), "tps": float(vals[i * 3 + 1]), "mb_s": float(vals[i * 3 + 2])}
        except (ValueError, IndexError):
            pass
    return d


def read_latency(path):
    """1 MB uncached read of a game archive, at a moving offset: the disk as the game sees it."""
    if not path:
        return None
    try:
        fd = os.open(path, os.O_RDONLY)
        try:
            import fcntl
            fcntl.fcntl(fd, 48, 1)  # F_NOCACHE
            size = os.fstat(fd).st_size
            off = (int(time.time() * 7919) * 1048576) % max(size - 1048576, 1)
            t = time.perf_counter()
            os.pread(fd, 1048576, off)
            return round((time.perf_counter() - t) * 1000, 2)
        finally:
            os.close(fd)
    except OSError:
        return None


def system_misc():
    therm = run(["pmset", "-g", "therm"])
    batt = run(["pmset", "-g", "batt"])
    return {
        "thermal": " ".join(l.strip() for l in therm.splitlines() if "=" in l or "level" in l.lower())[:200],
        "power_source": "AC" if "AC Power" in batt else ("battery" if "Battery Power" in batt else "?"),
        "battery_pct": (re.search(r"(\d+)%", batt) or [None, None])[1],
        "low_power": run(["pmset", "-g"]).count("lowpowermode         1") > 0,
        "load": run(["sysctl", "-n", "vm.loadavg"]).strip(),
        "uptime": run(["uptime"]).strip()[:80],
    }


def busiest(n=5):
    rows = run(["ps", "-axo", "pcpu=,comm="]).splitlines()
    items = []
    for r in rows:
        f = r.strip().split(None, 1)
        if len(f) == 2:
            try:
                items.append((float(f[0]), os.path.basename(f[1])))
            except ValueError:
                pass
    items.sort(reverse=True)
    return [f"{c:.0f}% {n_}" for c, n_ in items[:n]]


def open_files(pid):
    out = run(["lsof", "-p", str(pid), "-Fn"], timeout=15)
    names = [l[1:] for l in out.splitlines() if l.startswith("n")]
    archives = sorted({os.path.basename(n) for n in names if re.search(r"\.(zip|pak|bin|xvc|dat|tex)$", n, re.I)})
    nets = [n for n in names if "->" in n]
    return {"open_files": len(names), "archives_open": archives[:40], "net_connections": len(nets)}


def net(pid):
    out = run(["nettop", "-P", "-L", "1", "-p", str(pid), "-J", "bytes_in,bytes_out"], timeout=8).splitlines()
    for l in out[1:]:
        f = l.split(",")
        if len(f) >= 3:
            try:
                return {"bytes_in": int(f[-2]), "bytes_out": int(f[-1])}
            except ValueError:
                pass
    return {}


WAITS = {
    "file_io": re.compile(r"\b(pread|read|__pread|preadv|readv|NtReadFile|__open|open_nocancel|fcntl|getattrlist|stat64|fstat)\b"),
    "wineserver": re.compile(r"(wine_server_call|server_call_unlocked|wait_reply|send_request|read_reply_data|__recvmsg|recvmsg)"),
    "gpu": re.compile(r"(vkWaitForFences|vkQueueSubmit|waitUntilCompleted|MTLCommandBuffer|IOGPU|IOAccel|kk_|vkd3d|dxgi_|AGX)"),
    "sync": re.compile(r"(psynch_cvwait|psynch_mutexwait|semaphore_wait|__ulock_wait|kevent|mach_msg|NtWaitFor)"),
}


def stacks(pid, folder, tick):
    path = os.path.join(folder, "stacks", f"stack-{tick:05d}.txt")
    out = run(["sample", str(pid), "3", "-mayDie"], timeout=40)
    if not out:
        return {}
    with open(path, "w") as fh:
        fh.write(redact(out))
    counts = {k: 0 for k in WAITS}
    # sample's thread blocks: "    NNN Thread_xxx ..." followed by the call tree; the deepest frames show the wait
    for block in re.split(r"\n\s+\d+ Thread_", out)[1:]:
        tail = "\n".join(block.splitlines()[-6:])
        for k, rx in WAITS.items():
            if rx.search(tail):
                counts[k] += 1
                break
    return counts


def log_counts(game_log, pos):
    try:
        with open(game_log, errors="replace") as fh:
            fh.seek(pos)
            text = fh.read()
            pos = fh.tell()
    except OSError:
        return {}, pos
    return {"game_log_warn": len(re.findall(r"\bwarn", text, re.I)), "game_log_err": len(re.findall(r"\berr", text, re.I)),
            "vkd3d_warn": text.count("vkd3d"), "wine_err": len(re.findall(r"^\w+:err:", text, re.M)),
            "streaming_lines": len(re.findall(r"stream|bandwidth|débit", text, re.I))}, pos


def latest_session():
    s = sorted(glob.glob(os.path.join(HOME, "Library/Logs/MetalHorizon/sessions/*")))
    return s[-1] if s else None


def game_archive(pid):
    """The biggest game file the game has open, for the latency read."""
    out = run(["lsof", "-p", str(pid), "-Fn"], timeout=15)
    best = (0, None)
    for l in out.splitlines():
        if l.startswith("n") and os.path.isfile(l[1:]) and "/Documents/" in l + "/Volumes/":
            try:
                size = os.path.getsize(l[1:])
            except OSError:
                continue
            if size > best[0]:
                best = (size, l[1:])
    return best[1]


def rate(cur, prev, key, seconds):
    if not prev or key not in cur or key not in prev or seconds <= 0:
        return None
    return round((cur[key] - prev[key]) / seconds, 1)


def start():
    stamp = time.strftime("%Y-%m-%dT%H-%M-%S")
    folder = os.path.join(ROOT, stamp)
    os.makedirs(os.path.join(folder, "stacks"), exist_ok=True)
    with open(os.path.join(ROOT, "current"), "w") as fh:
        fh.write(folder)
    print(f"Blackwell Probe: recording in {redact(folder)}; waiting for {GAME}…", flush=True)
    pid = None
    while not pid:
        pid = game_pid()
        if not pid:
            time.sleep(2)
    print(f"game found: pid {pid}", flush=True)
    timeline = open(os.path.join(folder, "timeline.jsonl"), "w")
    display = run(["system_profiler", "SPDisplaysDataType"], timeout=30)
    static = {"display": " ".join(re.findall(r"(Resolution: .*|UI Looks like: .*|Refresh Rate: .*)", display))[:300],
              "game_volume": run(["df", "-h", os.path.join(HOME, "Documents")]).splitlines()[-1:],
              "volume_type": run(["diskutil", "info", "/"]).split("Type (Bundle):")[-1].split("\n")[0].strip(),
              "cores": os.cpu_count(), "macos": run(["sw_vers", "-productVersion"]).strip(),
              "chip": run(["sysctl", "-n", "machdep.cpu.brand_string"]).strip(), "measurements": 100}
    timeline.write(json.dumps({"static": static}) + "\n")
    session = latest_session()
    game_log = os.path.join(session, "game.log") if session else None
    log_pos = os.path.getsize(game_log) if game_log and os.path.exists(game_log) else 0
    archive = game_archive(pid)
    crashes_before = set(glob.glob(os.path.join(HOME, "Library/Logs/DiagnosticReports/*")))
    prev_ru, prev_t, prev_vm, tick, prev_task = None, time.time(), None, 0, None
    stop = {"now": False}
    signal.signal(signal.SIGINT, lambda *_: stop.update(now=True))
    signal.signal(signal.SIGTERM, lambda *_: stop.update(now=True))
    while not stop["now"]:
        t0 = time.time()
        ru = rusage(pid)
        if ru is None:
            # the process followed ended (a short-lived launch, or the game itself): look for the game again
            for _ in range(30):
                pid = game_pid()
                if pid and rusage(pid):
                    break
                time.sleep(2)
            else:
                break
            ru, prev_ru, prev_task = rusage(pid), None, None
            archive = game_archive(pid)
            print(f"following pid {pid}", flush=True)
            continue
        try:
            tick_once = True
            dt = t0 - prev_t
            rec = {"t": time.strftime("%H:%M:%S"), "tick": tick}
            th = threads(pid)
            rec["threads"] = th
            if prev_ru:
                cpu_ns = ((ru["user_time"] - prev_ru["user_time"]) + (ru["system_time"] - prev_ru["system_time"])) * TICK_NS
                rec["cpu_pct"] = round(cpu_ns / (dt * 1e9) * 100, 1)
                rec["user_pct"] = round((ru["user_time"] - prev_ru["user_time"]) * TICK_NS / (dt * 1e9) * 100, 1)
                rec["sys_pct"] = round((ru["system_time"] - prev_ru["system_time"]) * TICK_NS / (dt * 1e9) * 100, 1)
                for k in ("diskio_bytesread", "diskio_byteswritten", "logical_writes", "instructions", "cycles",
                          "billed_energy", "interrupt_wkups", "pkg_idle_wkups", "pageins"):
                    rec[k + "_s"] = rate(ru, prev_ru, k, dt)
                if rec.get("cycles_s"):
                    rec["ipc"] = round((rec.get("instructions_s") or 0) / rec["cycles_s"], 2)
            rec["resident_mb"] = ru["resident_size"] // 1048576
            rec["footprint_mb"] = ru["phys_footprint"] // 1048576
            rec["peak_footprint_mb"] = ru["lifetime_max_phys_footprint"] // 1048576
            rec["proc"] = proc_cpu_mem(pid)
            rec["gpu"] = gpu()
            v = vm()
            rec["vm"] = {k: v.get(k) for k in ("pages_free", "pages_active", "pages_inactive", "pages_wired_down",
                                               "pages_occupied_by_compressor", "pages_purgeable", "swap_used_mb", "pressure_level")}
            if prev_vm:
                for k in ("pageins", "pageouts", "swapins", "swapouts", "compressions", "decompressions"):
                    if k in v and k in prev_vm:
                        rec["vm"][k + "_s"] = round((v[k] - prev_vm[k]) / dt, 1)
            rec["helpers"] = {name: [proc_cpu_mem(p) for p in pids_named(frag)][:3] for name, frag in
                              (("wineserver", "wineserver"), ("xodus_service", "xodus-service"), ("winedevice", "winedevice"),
                               ("metalhorizon", "MetalHorizon.app/Contents/MacOS"))}
            tp = top_pid(pid, prev_task, dt)
            prev_task = tp.pop("_raw")
            rec["top"] = tp
            if tick % 2 == 0:
                rec["disk"] = disk()
            if tick % 5 == 0:
                rec["read_latency_ms"] = read_latency(archive)
                rec["files"] = open_files(pid)
                rec["net"] = net(pid)
                rec["system"] = system_misc()
                rec["busiest"] = busiest()
                rec["spotlight_cpu"] = sum(proc_cpu_mem(p).get("cpu", 0) for p in pids_named("mds_stores"))
                rec["time_machine"] = "Running = 1" in run(["tmutil", "status"])
            if game_log:
                counts, log_pos = log_counts(game_log, log_pos)
                rec["log"] = counts
            if tick % 22 == 0:
                rec["stacks"] = stacks(pid, folder, tick)
            if tick % 30 == 0:
                new = set(glob.glob(os.path.join(HOME, "Library/Logs/DiagnosticReports/*"))) - crashes_before
                rec["new_crash_reports"] = [os.path.basename(n) for n in new]
                errs = run(["log", "show", "--last", "60s", "--style", "compact", "--predicate",
                            f"processID == {pid} AND messageType == error"], timeout=20)
                rec["macos_log_errors"] = max(len(errs.splitlines()) - 1, 0)
            # detections
            flags = []
            if (rec.get("gpu", {}).get("Device Utilization %") or 0) > 95:
                flags.append("gpu>95%")
            if th["disk_wait"] >= 3:
                flags.append(f"{th['disk_wait']} threads in disk wait")
            if rec.get("read_latency_ms") and rec["read_latency_ms"] > 50:
                flags.append(f"slow disk read {rec['read_latency_ms']} ms")
            if str(v.get("pressure_level")) not in ("1", "", "None"):
                flags.append(f"memory pressure {v.get('pressure_level')}")
            rec["flags"] = flags
            timeline.write(redact(json.dumps(rec)) + "\n")
            timeline.flush()
            prev_ru, prev_t, prev_vm, tick = ru, t0, v, tick + 1
        except Exception as error:
            with open(os.path.join(folder, "errors.log"), "a") as fh:
                fh.write(f"{time.strftime('%H:%M:%S')} tick {tick}: {error!r}\n")
            prev_t, tick = t0, tick + 1
        time.sleep(max(0.0, 2.0 - (time.time() - t0)))
    timeline.close()
    print("game gone: writing the report", flush=True)
    report(folder)


def mark(note):
    folder = open(os.path.join(ROOT, "current")).read().strip()
    with open(os.path.join(folder, "marks.jsonl"), "a") as fh:
        fh.write(json.dumps({"t": time.strftime("%H:%M:%S"), "note": note}) + "\n")
    print(f"marked {time.strftime('%H:%M:%S')}: {note}")


def stats(values):
    v = sorted(x for x in values if isinstance(x, (int, float)))
    if not v:
        return "-"
    p95 = v[min(len(v) - 1, int(len(v) * 0.95))]
    return f"min {v[0]:.1f} · mean {sum(v) / len(v):.1f} · max {v[-1]:.1f} · p95 {p95:.1f}"


def report(folder=None):
    folder = folder or open(os.path.join(ROOT, "current")).read().strip()
    rows = [json.loads(l) for l in open(os.path.join(folder, "timeline.jsonl")) if l.strip()]
    static = rows[0].get("static", {}) if rows else {}
    rows = [r for r in rows if "tick" in r]
    marks = [json.loads(l) for l in open(os.path.join(folder, "marks.jsonl"))] if os.path.exists(os.path.join(folder, "marks.jsonl")) else []
    g = lambda r, *k: (lambda x: x)(__import__("functools").reduce(lambda a, b: a.get(b) if isinstance(a, dict) else None, k, r))
    lines = [f"# Blackwell Probe report", "", f"{len(rows)} ticks of 2 s · {len(marks)} marks · {static.get('chip')} · macOS {static.get('macos')}", ""]
    series = {
        "game CPU %": [r.get("cpu_pct") for r in rows], "system CPU %": [r.get("sys_pct") for r in rows],
        "threads in disk wait": [g(r, "threads", "disk_wait") for r in rows],
        "busiest thread %": [(g(r, "threads", "top") or [None])[0] for r in rows],
        "disk read MB/s (game)": [(r.get("diskio_bytesread_s") or 0) / 1048576 for r in rows],
        "read latency ms": [r.get("read_latency_ms") for r in rows],
        "GPU device %": [g(r, "gpu", "Device Utilization %") for r in rows],
        "GPU renderer %": [g(r, "gpu", "Renderer Utilization %") for r in rows],
        "GPU tiler %": [g(r, "gpu", "Tiler Utilization %") for r in rows],
        "GPU memory in use MB": [(g(r, "gpu", "In use system memory") or 0) / 1048576 for r in rows],
        "footprint MB": [r.get("footprint_mb") for r in rows], "IPC": [r.get("ipc") for r in rows],
        "context switches /s": [g(r, "top", "csw") for r in rows], "Mach msgs sent": [g(r, "top", "msgsent") for r in rows],
        "BSD syscalls": [g(r, "top", "sysbsd") for r in rows], "page-ins /s (Mac)": [g(r, "vm", "pageins_s") for r in rows],
        "decompressions /s": [g(r, "vm", "decompressions_s") for r in rows], "swap MB": [g(r, "vm", "swap_used_mb") for r in rows],
        "wineserver CPU %": [(g(r, "helpers", "wineserver") or [{}])[0].get("cpu") for r in rows],
    }
    lines += ["## Over the whole run", "", "| measure | values |", "|---|---|"] + [f"| {k} | {stats(v)} |" for k, v in series.items()] + [""]
    waits = {}
    for r in rows:
        for k, n in (r.get("stacks") or {}).items():
            waits.setdefault(k, []).append(n)
    if waits:
        lines += ["## What the threads wait on (call stacks)", ""] + [f"- {k}: {stats(v)} threads" for k, v in waits.items()] + [""]
    flagged = [r for r in rows if r.get("flags")]
    lines += [f"## Detections ({len(flagged)} ticks)", ""] + [f"- {r['t']}: {', '.join(r['flags'])}" for r in flagged[:60]] + [""]
    for m in marks:
        hh, mm, ss = map(int, m["t"].split(":"))
        at = hh * 3600 + mm * 60 + ss
        near = [r for r in rows if abs((lambda t: int(t[0]) * 3600 + int(t[1]) * 60 + int(t[2]))(r["t"].split(":")) - at) <= 10]
        lines += [f"## Around the mark {m['t']} ({m['note']}), ±10 s", ""]
        for k, v in series.items():
            idx = [rows.index(r) for r in near]
            lines.append(f"- {k}: {stats([v[i] for i in idx])} (whole run: {stats(v)})")
        lines.append("")
    open(os.path.join(folder, "report.md"), "w").write(redact("\n".join(lines)))
    z = folder + ".zip"
    with zipfile.ZipFile(z, "w", zipfile.ZIP_DEFLATED) as zf:
        for base, _, files in os.walk(folder):
            for f in files:
                p = os.path.join(base, f)
                zf.write(p, os.path.relpath(p, os.path.dirname(folder)))
    print(f"report: {redact(os.path.join(folder, 'report.md'))}\nzip: {redact(z)}")


if __name__ == "__main__":
    cmd = sys.argv[1] if len(sys.argv) > 1 else "start"
    if cmd == "start":
        start()
    elif cmd == "mark":
        mark(" ".join(sys.argv[2:]) or "here")
    elif cmd == "report":
        report(sys.argv[2] if len(sys.argv) > 2 else None)
    elif cmd == "list":
        print(MEASUREMENTS)
    else:
        print(__doc__)
