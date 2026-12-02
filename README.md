# ECEN 426 Project: Reproducing and Extending UniZK

Team 2, Computer Hardware Unconditional Defenders: Trenton Shaw, Charles Schlichenmeyer, Luke Shull (Texas A&M, ECEN 426 / 759).

This repository holds the scripts, logs, and write-up for our reproduction of **UniZK**, a hardware accelerator for hash-based zero-knowledge proofs (Plonky2 and Starky):

> C. Wang and M. Gao, "UniZK: Accelerating zero-knowledge proof with unified hardware and flexible kernel mapping," in *Proc. ASPLOS*, 2025. Artifact: <https://github.com/tsinghua-ideal/UniZK>

We ran the authors' open-source artifact (CPU baselines plus the cycle-accurate simulator) on the TAMU FASTER cluster, compared the results with the paper, and then ran over 100 additional simulations and CPU/GPU experiments to find out where the reported speedups come from and where the accelerator's bottlenecks are.

- Final report: `Ecen426_final.pdf` (IEEE conference format; LaTeX source in `Ecen426_final.tex`)
- Slides: `ECEN_426_Final_Report.pptx`
- Presentation video: <https://youtu.be/rcOIte8EWg0>

## Results at a glance

**The simulator reproduces.** Simulated UniZK times for all six Plonky2 workloads and all Starky+Plonky2 stages match the paper within 0.25%.

**The CPU speedups only partly reproduce.** Speedup is CPU proving time divided by simulated UniZK time. Our CPU is a 64-core Xeon, the paper's is an 80-thread Xeon, and the per-workload numbers move a lot.

| Workload | Paper CPU speedup | Ours (mean of repeated runs) | UniZK time, paper / ours (s) |
|---|---|---|---|
| Factorial | 70x | 72.7x | 0.828 / 0.828 |
| Fibonacci | 147x | 149.6x | 0.023 / 0.023 |
| ECDSA | 115x | 125.5x | 0.065 / 0.065 |
| SHA-256 | 61x | 62.8x | 0.908 / 0.908 |
| Image Crop | 64x | 78.0x | 0.373 / 0.373 |
| MVM | 124x | 82.2x | 0.320 / 0.320 |
| **Average** | **96.8x** | **95.1x** | |

Single CPU runs vary by 2-7% (up to 15% depending on NUMA placement), so treat any one speedup as uncertain by at least that much.

**What the extensions found**

- Only the hash kernel scales with VSA tile count (about 2.0M + 153M/n cycles for Fibonacci). The NTT and the "everything else" remainder are limited by the memory system. Going from 32 to 64 tiles buys only about 12% end to end.
- At 32 tiles the remainder (polynomial and layout work) is 51.5% of UniZK time but only 16.7% of single-thread CPU time.
- Scratchpad above 8 MB helps the NTT but the remainder gets an irregular slowdown at 18-32 MB. It follows DRAM access order and address mapping, not request volume or queue depth.
- Zero-knowledge mismatch: the artifact pairs a zero-knowledge-on CPU baseline with a zero-knowledge-off simulator, and the paper's own times appear to use the same pairing (inferred from the numbers; the paper does not state it). For Fibonacci the matched speedup is 148x (both on) or 57x (both off) against 159x for the mismatched pair.
- Our A100 baseline is 2.7 s for Fibonacci against the paper's 0.736 s. About 0.7 s is fixed CUDA start-up, and the rest is host-bound work in the plonky2-gpu implementation.

## Repository contents

The scripts are written to live in the root of a checkout of the UniZK artifact and write results into subfolders next to them. Adjust paths if you arrange them differently.

| File | What it does |
|---|---|
| `run_sweep.sh`, `run_sweep2.sh` + `sweep_followup.slurm` | Fibonacci sweeps over tiles, scratchpad, and DRAM channels; kernel isolation; Starky CPU reruns |
| `run_extras.sh` + `extras.slurm` | Single-block SHA-256, per-kernel channel scaling, CPU thread sweep, single-thread profile, unit tests |
| `run_extras2.sh` + `extras2.slurm` | Round 2: direct remainder (`-e 2`/`-e 3`), tiles x channels grid, scratchpad studies, ECDSA, size/blowup/zero-knowledge variants, CPU repeats and NUMA, scratchpad-mechanism tests |
| `run_gpu.sh` + `gpu.slurm` | Builds the pinned plonky2-gpu commit and times Fibonacci and Factorial at 2^20 steps on an A100 |
| `run_gpu_diag.sh` + `gpu_diag.slurm` | GPU start-up cost, host-core pinning, CUDA vs host-only backend |
| `run_gpu_prof.sh` + `gpu_prof.slurm` | GPU start-up profile (written, **not yet run**) |
| `analyze_free.py` | Summarizes simulator logs (cycles, traffic, bandwidth per kernel) |
| `fig_sweeps.pdf`, `fig_new.pdf`, `tab_*.tex` | Figures and tables used by the report |
| `FILE_REGISTRY.md` | Every result file we received, which job produced it, and where the report uses it |

## Running it on FASTER

FASTER compute nodes have no internet, so each script has a `prepare` step you run on a login node first.

```bash
# 1. Login node (has internet): install the toolchain, fetch crates, clone dependencies
bash run_extras2.sh prepare

# 2. Submit suites. They are independent, so several can run at once.
sbatch extras2.slurm run other
sbatch extras2.slurm run grid
sbatch --cpus-per-task=64 --mem=128G extras2.slurm run cpurep    # CPU suites need all 64 cores
sbatch --time=16:00:00 extras2.slurm run faczksim                  # about 11 h

# GPU baseline (needs the gpu partition and an A100)
bash run_gpu.sh prepare
sbatch gpu.slurm
sbatch gpu_diag.slurm                                              # after gpu.slurm has built the binaries
```

Results appear in `extras/`, `extras2/`, `sweeps_followup/`, and `gpu_results/`. Simulator runs skip themselves if `memory_system_cycles` already exists in their output folder; CPU runs always rerun. Add your `#SBATCH --account=...` line to the `.slurm` files if FASTER requires one.

**Software used:** Rocky Linux 8.10, Rust `nightly-2025-02-01`, GCC 11.3.0, CMake 3.29.3, CUDA 13.3 (GPU runs). The artifact's own README asks for Rust 1.80, g++ 11.4, and CMake 3.22; the older nightly fails on the `time` crate, which is why we use a newer one.

**Hardware used:** two Intel Xeon Platinum 8352Y sockets (64 cores, 256 GB RAM) for CPU baselines and simulation; one NVIDIA A100-PCIE-40GB for the GPU baseline (the paper used an 80 GB A100).

## Extensions beyond the paper

- Sweeps of VSA tiles, DRAM channels, scratchpad size, and tiles x channels
- Per-kernel isolation: `-e 0` (NTT), `-e 1` (hash), and two modes we added, `-e 2` (everything else) and `-e 3` (everything else without transposes). These patch a private copy of the simulator only
- A second workload (ECDSA), circuit-size and FRI-blowup variants, zero-knowledge on/off for both CPU and simulator
- Repeated CPU runs, thread scaling (1 to 64 threads), NUMA pinning
- An independent A100 baseline and a diagnosis of why Fibonacci is slower than the paper's

## Known limitations and open items

- Most sweeps use Fibonacci only; ECDSA confirmed the kernel split but SHA-256 and MVM were not swept.
- Five of the six single-run CPU times and two UniZK times (Factorial, MVM) in the report's Table I are carried over from Submission 1 and cannot be traced to the logs we have.
- The scratchpad slow-region mechanism is inferred; the simulator prints no row-buffer counters. The 8 Gb DRAM-organization test produced empty logs twice and has no result.
- The GPU start-up profile (`run_gpu_prof.sh`) has not been run.
- The peak bandwidth used for utilization percentages (1,099 GB/s) is fitted to the paper's Fibonacci NTT figure, not read from the configuration.
- Energy comparisons use the paper's 96.4 W and the CPU's nominal TDP. We did not measure power.

## Acknowledgments

This work builds directly on the UniZK paper and its artifact. All original ideas and results being reproduced belong to its authors (Cheng Wang and Mingyu Gao, Tsinghua University). We used Ramulator2 for DRAM timing as the artifact does.

## License

Our scripts and write-up are for academic use in ECEN 426. The UniZK artifact and the plonky2-gpu repository are under their own licenses; check each before redistributing.