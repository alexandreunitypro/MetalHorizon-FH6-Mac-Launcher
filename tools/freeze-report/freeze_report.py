#!/usr/bin/env python3
"""Blackwell NEXT freeze report: what the game's busiest threads were running when it froze.

    python3 -I tools/freeze-report/freeze_report.py <session folder, or a freeze-*.txt and its vmmap.txt>

The app captures, when one of the game's threads keeps a whole core for 2 s (GameCPURecorder), its stacks with
macOS's sample (freeze-<time>.txt) and the process's memory map (vmmap.txt). Each frame is put in a part of the
stack: the game's own code (inside forzahorizon6.exe), FEX (xtajit64.dll: translating x86 code), FEX's code cache
(translated code, anonymous executable memory), vkd3d-proton / DXVK, other Windows DLLs, Wine (ntdll.so...),
KosmicKrisp, Metal and the GPU driver, or waiting in the kernel. Reading only: nothing is changed.
"""
import collections, os, re, struct, sys

WAITS = ('read', '__ulock_wait2', '__select', '__psynch_cvwait', '__workq_kernreturn', 'mach_msg2_trap',
         'semaphore_wait_trap', 'semaphore_wait_signal_trap', '__semwait_signal', 'start_wqthread', '__psynch_mutexwait',
         'swtch_pri', 'kevent', 'poll', '__sigsuspend', 'kevent_id', 'mach_msg_trap')


def pe_size(path):
    """SizeOfImage from a PE file's header, or None."""
    try:
        with open(path, 'rb') as f:
            head = f.read(4096)
        off = struct.unpack_from('<I', head, 0x3c)[0]
        if head[off:off + 4] != b'PE\0\0':
            return None
        return struct.unpack_from('<I', head, off + 24 + 56)[0]
    except (OSError, struct.error):
        return None


def read_map(path):
    """Windows modules (base, end, name) and executable anonymous ranges from vmmap -wide."""
    modules, anon_exec = [], []
    row = re.compile(r'^(.{0,40}?)\s+([0-9a-f]+)-([0-9a-f]+)\s+\[.*?\]\s+([rwx-]{3})/([rwx-]{3})\s+SM=\S+\s*(.*)$')
    for line in open(path, errors='replace'):
        m = row.match(line.rstrip('\n'))
        if not m:
            continue
        kind, start, end, prot, detail = m.group(1).strip(), int(m.group(2), 16), int(m.group(3), 16), m.group(4), m.group(6).strip()
        low = detail.lower()
        if low.endswith(('.dll', '.exe')) or 'xodus-image' in low:
            name = 'forzahorizon6.exe' if 'xodus-image' in low else os.path.basename(detail)
            size = pe_size(detail) or (0x10000000 if name == 'forzahorizon6.exe' else 0x400000)
            modules.append((start, start + size, name))
        elif 'x' in prot and not detail and kind.startswith(('Untagged', 'VM_ALLOCATE', 'JIT')):
            anon_exec.append((start, end))
    return sorted(set(modules)), anon_exec


def part(frame, lib, addr, modules, anon_exec):
    if lib == '<unknown binary>' and addr is not None:
        for start, end, name in modules:
            if start <= addr < end:
                if name == 'forzahorizon6.exe':
                    return "the game's own code (forzahorizon6.exe)"
                if name.lower() in ('xtajit64.dll', 'libarm64ecfex.dll', 'xtajit.dll'):
                    return 'FEX, translating x86 code (xtajit64.dll)'
                if name.lower() in ('d3d12core.dll', 'd3d12.dll', 'dxgi.dll', 'd3d11.dll'):
                    return 'vkd3d-proton / DXVK (%s)' % name
                return 'Windows DLL %s' % name
        for start, end in anon_exec:
            if start <= addr < end:
                return "FEX's code cache (translated game code)"
        return 'unknown address'
    if frame in WAITS:
        return 'waiting (kernel)'
    if lib.startswith('libvulkan_kosmickrisp'):
        return 'KosmicKrisp (Vulkan on Metal)'
    if any(k in lib for k in ('Metal', 'AGX', 'IOGPU', 'IOKit', 'IOSurface')) or frame.startswith(('-[AGX', '-[MTL', 'iokit_')):
        return 'Metal / GPU driver'
    if lib.endswith('.so') or lib == 'wine':
        return 'Wine (%s)' % lib
    return 'macOS (%s)' % lib


def read_sample(path, modules, anon_exec):
    """Per thread: total samples, self samples per part, and inclusive samples per part."""
    threads, cur, stack = [], None, []
    # "<count> <frame>  (in <library>)" then anything ("+ 248", "load address 0x... + 0x...") and "[0x<address>]"
    frame_re = re.compile(r'^([\s+!:|]*)(\d+) (.*?)  \(in (.*?)\)(?:.*?\[(0x[0-9a-f]+)(?:,0x[0-9a-f]+)*\])?\s*$')
    lines = open(path, errors='replace').read().split('\n')
    for i, line in enumerate(lines):
        t = re.match(r'^    (\d+) Thread_(\S+)(.*)', line)
        if t:
            cur = {'id': t.group(2).rstrip(':'), 'total': int(t.group(1)), 'extra': t.group(3).strip(),
                   'self': collections.Counter(), 'incl': collections.Counter(), 'leaves': collections.Counter()}
            threads.append(cur); stack = []
            continue
        if line.startswith(('Total number in stack', 'Sort by top of stack', 'Binary Images')):
            cur = None
        if cur is None:
            continue
        m = frame_re.match(line)
        if not m:
            continue
        depth = len(m.group(1)); count = int(m.group(2)); frame = m.group(3); lib = m.group(4)
        addr = int(m.group(5), 16) if m.group(5) else None
        p = part(frame, lib, addr, modules, anon_exec)
        while stack and stack[-1][0] >= depth:
            stack.pop()
        stack.append((depth, p))
        nxt = frame_re.match(lines[i + 1]) if i + 1 < len(lines) else None
        child = nxt and len(nxt.group(1)) > depth
        if not child:
            cur['self'][p] += count
            cur['leaves'][(frame if lib != '<unknown binary>' else p) + '  [' + os.path.basename(lib) + ']'] += count
            for q in set(x[1] for x in stack):
                cur['incl'][q] += count
    return threads


def report(sample_path, map_path, top=4):
    modules, anon_exec = read_map(map_path) if map_path and os.path.exists(map_path) else ([], [])
    threads = read_sample(sample_path, modules, anon_exec)
    out = ['== %s' % os.path.basename(sample_path),
           '   (%d Windows modules and %d executable anonymous ranges in the memory map%s)' % (
               len(modules), len(anon_exec), '' if modules else '; no vmmap.txt: addresses not named')]
    ranked = []
    for t in threads:
        n = sum(t['self'].values()) or 1
        running = n - t['self'].get('waiting (kernel)', 0)
        ranked.append((running, t, n))
    # busiest by samples running, not by share: a thread seen twice at 100% is not the one that froze the game
    ranked.sort(key=lambda r: -r[0])
    for running, t, n in ranked[:top]:
        out.append('thread %s: running %d of %d samples (%d%%)' % (t['id'], running, n, round(running * 100 / n)))
        out.append('   time spent in (the frame running):  ' + ', '.join(
            '%s %d%%' % (k, round(v * 100 / n)) for k, v in t['self'].most_common(5)))
        out.append('   on the stack at all:                ' + ', '.join(
            '%s %d%%' % (k, round(v * 100 / n)) for k, v in t['incl'].most_common(6) if k != 'waiting (kernel)'))
        out.append('   busiest frames: ' + '; '.join('%s %d%%' % (k, round(v * 100 / n)) for k, v in t['leaves'].most_common(4)))
    return '\n'.join(out)


def main():
    args = sys.argv[1:]
    if not args:
        print(__doc__); return 1
    if len(args) == 1 and os.path.isdir(args[0]):
        folder = args[0]
        samples = sorted(f for f in os.listdir(folder) if f.startswith('freeze-') or f.endswith('freeze.txt'))
        if not samples:
            print('no freeze-*.txt in %s: no thread kept a full core for 2 s in that session' % folder); return 0
        for f in samples:
            print(report(os.path.join(folder, f), os.path.join(folder, 'vmmap.txt'))); print()
        return 0
    print(report(args[0], args[1] if len(args) > 1 else None))
    return 0


if __name__ == '__main__':
    sys.exit(main())
