import re,glob,os,sys
from pathlib import Path

# Save the report beside this script, replacing the previous report each run.
sys.stdout = open(Path(__file__).with_suffix(".txt"), "w", encoding="utf-8", buffering=1)
S1="/home/charlesschlich/ECEN-426-Project/UniZK/sweeps"
S2="/scratch/user/charlesschlich/unizk-prepared.mKmgGK/sweeps_followup"
def parse(d):
    so=open(f"{d}/stdout.txt").read(); lg=open(f"{d}/fibonacci.log").read()
    tot=int(re.search(r"^total: (\d+)",so,re.M).group(1))
    hist={}
    for m in re.finditer(r"^(\d+): (\d+), (\d+)%, in (\d+)%",so,re.M): hist[int(m.group(1))]=(int(m.group(2)),int(m.group(3)))
    cyc=int(re.search(r"memory_system_cycles: (\d+)",lg).group(1))
    rd=int(re.search(r"total_num_read_requests: (\d+)",lg).group(1)); wr=int(re.search(r"total_num_write_requests: (\d+)",lg).group(1))
    return dict(tot=tot,cyc=cyc,rd=rd,wr=wr,req=rd+wr,hist=hist)
R={}
for d in glob.glob(S1+"/*"): R["s1_"+os.path.basename(d)]=parse(d)
for d in glob.glob(S2+"/*"): R["s2_"+os.path.basename(d)]=parse(d)
def row(k):
    r=R[k]; t=r["cyc"]/1e9  # seconds at 1GHz
    return f"{k:16s} cyc={r['cyc']/1e6:8.3f}M total={r['tot']/1e9:7.3f}GB req={r['req']/1e6:7.2f}M (x64B={r['req']*64/1e9:6.2f}GB) rd/wr={r['rd']/r['wr']:.2f}  BW(total)={r['tot']/t/1e9:6.0f}GB/s BW(req64)={r['req']*64/t/1e9:6.0f}GB/s"
print("== tiles / kernel isolation");
for t in (4,8,16,32,64):
    for p in ("s2_ntt_tiles_","s2_hash_tiles_"): print(row(p+str(t)))
print(row("s1_only_ntt"),"\n",row("s1_only_hash"),"\n",row("s1_tiles_32"),"\n",row("s2_base"))
print("== full runs by tile (sweep1)")
for t in (4,8,16,32,64): print(row(f"s1_tiles_{t}"))
# remainder at 32 tiles (sweep1: only_ntt/only_hash are -t 32)
f=R["s1_tiles_32"];n=R["s1_only_ntt"];h=R["s1_only_hash"]
rem={k:f[k]-n[k]-h[k] for k in("tot","cyc","rd","wr","req")}
print("== remainder@32 tiles: cyc %.3fM total %.3fGB req %.2fM (x64 %.2fGB) BW(total) %.0f GB/s BW(req64) %.0f GB/s"%(rem["cyc"]/1e6,rem["tot"]/1e9,rem["req"]/1e6,rem["req"]*64/1e9,rem["tot"]/rem["cyc"],rem["req"]*64/rem["cyc"]))
for nm,r in(("NTT",n),("hash",h),("rem",rem)): print(nm,"share cyc %.1f%% total %.1f%% req %.1f%%"%(100*r["cyc"]/f["cyc"],100*r["tot"]/f["tot"],100*r["req"]/f["req"]))
print("== hash traffic/ req vs tiles (does traffic stay constant?)")
for t in (4,8,16,32,64):
    r=R[f"s2_hash_tiles_{t}"]; q=R[f"s2_ntt_tiles_{t}"]; print(t,"hash total %.3fGB req %.2fM | ntt total %.3fGB req %.2fM"%(r["tot"]/1e9,r["req"]/1e6,q["tot"]/1e9,q["req"]/1e6))
print("== dram channels");
for c in(16,32,64,128): print(row(f"s2_dram_{c}"))
print("== scratchpad")
for r_ in(1,2,4,8,16,32): print(row(f"s1_ram_{r_}"))
for r_ in(12,20,24,48,64): print(row(f"s2_ram_{r_}"))
print("== request-size histogram remainder (count) : bucket log2B  full / ntt / hash / remainder  (32 tiles)")
b=sorted(set(f["hist"])|set(n["hist"])|set(h["hist"]))
for k in b:
    a=f["hist"].get(k,(0,0))[0];x=n["hist"].get(k,(0,0))[0];y=h["hist"].get(k,(0,0))[0]
    print(k,a,x,y,a-x-y)
