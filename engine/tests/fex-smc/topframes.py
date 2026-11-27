import re, sys, collections, subprocess
lines=open(sys.argv[1],errors='replace').read().split('\n'); dll=sys.argv[2]; sym=sys.argv[3]; ndll=sys.argv[4]
fr=re.compile(r'^([\s+!:|]*)(\d+) (.*?)  \(in (.*?)\)(?:.*?\[(0x[0-9a-f]+)(?:,0x[0-9a-f]+)*\])?\s*$')
bases={'fex':int(sys.argv[5],16),'ntdll':int(sys.argv[6],16)}; cache={}
def nm(path, va):
    k=(path,va)
    if k not in cache: cache[k]=subprocess.run([sym,'--obj='+path,hex(va)],capture_output=True,text=True).stdout.split('\n')[0][:90]
    return cache[k]
threads=[]; cur=None
for i,l in enumerate(lines):
    m=re.match(r'^    (\d+) Thread_(\S+)', l)
    if m: cur={'id':m.group(2),'self':collections.Counter(),'incl':collections.Counter(),'n':0,'stack':[]}; threads.append(cur); continue
    if l.startswith(('Total number in stack','Sort by top')): cur=None
    if cur is None: continue
    f=fr.match(l)
    if not f: continue
    d=len(f.group(1)); n=int(f.group(2))
    a=int(f.group(5),16) if f.group(5) else None; lib=f.group(4); frame=f.group(3)
    if a and bases['fex']<=a<bases['fex']+0x4c0000: key='FEX '+nm(dll,0x180000000+a-bases['fex'])
    elif a and bases['ntdll']<=a<bases['ntdll']+0x400000: key='ntdll.dll '+nm(ndll,0x180000000+a-bases['ntdll'])
    elif lib=='<unknown binary>': key='JIT/other'
    else: key=frame+' ['+lib+']'
    st=cur['stack']
    while st and st[-1][0]>=d: st.pop()
    st.append((d,key))
    nxt=fr.match(lines[i+1]) if i+1<len(lines) else None
    if nxt and len(nxt.group(1))>d: continue
    cur['self'][key]+=n; cur['n']+=n
    for k in set(x[1] for x in st): cur['incl'][k]+=n
waits=('read [','__ulock_wait2','__psynch','__select','semaphore','mach_msg','__workq','kevent','__semwait')
def busy(t): return sum(v for k,v in t['self'].items() if not any(w in k for w in waits))
# the burst thread: the one with most FEX invalidation/handler frames on its stacks
t=max(threads, key=lambda t: sum(v for k,v in t['incl'].items() if 'Invalidat' in k or 'HandleRWX' in k or 'Compile' in k))
print('burst thread', t['id'], 'busy', busy(t), 'of', t['n'])
print(' time in (leaf):'); [print('   %5d  %s' % (v,k)) for k,v in t['self'].most_common(12)]
print(' on the stack (FEX functions):'); [print('   %5d  %s' % (v,k)) for k,v in t['incl'].most_common(40) if k.startswith(('FEX','ntdll'))][:0]
for k,v in [kv for kv in t['incl'].most_common(60) if kv[0].startswith(('FEX','ntdll'))][:16]: print('   %5d  %s' % (v,k))
