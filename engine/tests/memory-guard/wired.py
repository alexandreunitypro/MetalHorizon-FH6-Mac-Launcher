import ctypes, subprocess, sys, time
libc = ctypes.CDLL("/usr/lib/libSystem.B.dylib")
buf = (ctypes.c_uint64 * 64)()
def find():
    out = subprocess.run(["pgrep", "-f", sys.argv[1]], capture_output=True, text=True).stdout.split()
    return [int(p) for p in out]
end = time.time() + float(sys.argv[2])
while time.time() < end:
    for pid in find():
        if libc.proc_pid_rusage(pid, 4, buf) == 0:
            # rusage_info_v4: uuid (2 words), user, system, idle wakeups, interrupt wakeups, pageins, wired, resident, footprint
            print(time.strftime("%T"), pid, "wired %d MB resident %d MB footprint %d MB" % (buf[7] >> 20, buf[8] >> 20, buf[9] >> 20), flush=True)
    time.sleep(2)
