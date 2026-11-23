# UniZK project: file registry (keep updated)
Last updated: 2026-11-23 (added 89595fe0 mech/faczksim zip and 896cf3ae mechorg rerun).
Report tables: tab:ref/rep merged = Table I; Table II = tab:starky; tab:tiles, tab:bw, tab:gpu in body; tab:kbw, grid, threads, prof, gpudiag, zk, mech in appendix.

## A. Unique result files received
| File (first copy) | Duplicates received | From script / slurm | Job | Contents | Report use |
|---|---|---|---|---|---|
| 0ecb754d-unizk-3197669.out | bd2735af-..._1.out, 11dce5a0-..._1.out | Original run_unizk (suite all) + slurm (not in outputs) | 3197669 | Full sequential build + CPU/sim log; timed out in SHA-256 | Problems (24 h timeout); Plonky2 CPU single runs (Table I "single") |
| 2c71fad4-unizk-sweep-results-3222194.tar.gz | cb47bdcc-Sweep_1_Results.gz, 89874bf1-... | run_sweep.sh (attachment 06a2b438) | 3222194 | Fibonacci sweep 1: tiles 4-64, scratchpad 1-32 MB, only_ntt, only_hash | tab:tiles, Fig sweeps (a),(c), scratchpad |
| 48c55c7e-remaining.zip | 72c46069-All_Tests_but_Starky.zip, 7631b97b-... | run_unizk suite `remaining` | - | ECDSA, SHA-256, Image Crop, MVM, AES-Starky logs and configs | Table I (CPU single, UniZK times) |
| c15d1229-Sweep_2_Results.zip | fadd5c67-unizk-combined-results.zip, c79af417-... | run_sweep2.sh + sweep_followup.slurm | 3230481 | Starky CPU reruns (prove took lines) + build/env logs | Table II (full-node Starky CPU) |
| 1e8b63fe-extras-output-logs.zip | 3c4270f2-, a2773822-, 7efbe2af- | run_extras.sh + extras.slurm | - | Thread sweep (16/32 thr; Starky, SHA-256), per-kernel channel runs (kbw), 1-thread profile, unit tests, SHA-1 base/rec | tab:threads, tab:kbw, tab:prof, Problems (unit tests) |
| a7154050-extras2-gpu-results.zip | 29936c49-... | run_extras2.sh + extras2.slurm (suites other, grid, ramkernel, ramfine, ecdsa, var/numa) | - | 162 files: -e 2/-e 3 runs, tiles x channels grid, per-kernel scratchpad (rk_e0/e1/e2), fine scratchpad (rf), ECDSA, nolayout, early CPU var/NUMA | tab:grid, remainder split, Fig new (a),(b), ECDSA text, scratchpad text |
| 5d4dd9ea-extras2-gpu-latest-20261115-200028.zip | 91390af0-... | extras2 + gpu.slurm snapshot | 3265315-3265321 | CPU var (Fib, Fib-Starky), NUMA one/two socket, gpu-3265321.out (failed build) | CPU variance/NUMA text, Problems (GPU build) |
| 125cfe00-gpu-logs-3270889.zip | 1cccc0b2-... | run_gpu.sh + gpu.slurm | 3270889 | First GPU run: 0 MiB GPU memory (CPU-only) | Discarded; Problems/GPU detail |
| 33cfe900-gpu-logs-3271007.zip | 1ab0d039-... | run_gpu.sh (harness) + gpu.slurm | 3271007 | Valid A100 runs, 3x Fib/Fac, smoke tests, commitments, GPU memory, verification | tab:gpu |
| 74683a8c-extras2-size-3272093.zip | a7d6f8c1-... | run_extras2.sh suite `size` | 3272093 | Size 2^18/2^20/2^22, blowup (rate 4/5), ZK sim on, CPU 16-core variants | Size/blowup text, Fig new (d) sim side |
| 35d60ed2-zk64-3273495.out | 35d0ffba-... | zk64.slurm (heredoc, inline) | 3273495 | 64-core Fibonacci ZK off/on x3 | zk pairing (1.30 / 3.67 s), tab:zk, Fig new (d) |
| 6b6c8ecf-extras2-cpurep-3274669.zip | 1f8f5947-... | run_extras2.sh suite `cpurep` | 3274669 | CPU repeats x3: Factorial, ECDSA, SHA-256, Image Crop, MVM | Table I "mean, CV" |
| 1fb24994-gpu-diag-3274671.zip | 93229f9f-... | run_gpu_diag.sh + gpu_diag.slurm | 3274671 | GPU size sweep 2^12-2^20, core pinning 4-32, host-only, utilization trace | tab:gpudiag, Fig new (c), GPU text |
| 8f98ea52-extras2-faczkcpu-3274766.zip | cf8bacef-... | run_extras2.sh suite `faczkcpu` | 3274766 | Factorial CPU ZK off/on x3 | Factorial ZK (32.2 vs 60.2 s) |
| 89595fe0-extras2-mech-faczksim-results.zip | - | run_extras2.sh suites `faczksim`, `mechbase`, `mechmap`, `mechpend`, `mechorg` | 3274768 (faczksim), 3275593 (base), 3275594 (map), 3275595 (pend), 3275596 (org) | Factorial ZK-on sim (925.69M cycles); remainder-only (-e 2) at 16/17/18/19/20/48 MB under address mapping ChRaBaRoCo/MOP4CLXOR and queue 4/64; org8Gb runs have empty logs (failed) | tab:mech (appendix), scratchpad mechanism text, Factorial ZK pairing (65x/39x/73x) |
| 896cf3ae-extras2-mechorg-3276701.zip | - | run_extras2.sh suite `mechorg` (rerun) | 3276701 | Four org8Gb -e 2 runs (16/18/20/48 MB): fibonacci.log 0 bytes again; HBM2_8Gb is the only config change; Ramsim ends after ~5 s with no stats; cause unknown (needs simulator stderr) | tab:mech (row "failed twice") |
| 44877fd9-attachment.txt | - | zip command output | - | List of files zipped | none |
| 651d0d03-attachment.txt | - | artifact run_starky_test.sh on Olympus | - | Terminal log of Starky test build | Problems (early build) |
| a79988dc / d6ccdabf-analyze_free.txt | 0dd9649c-analyze_free.txt | analyze_free.py output | - | Tile/kernel/channel/scratchpad/request-size summaries | tab:bw, tab:tiles values |

## B. Scripts we made (all in /mnt/user-data/outputs)
| Script | Purpose | Run? |
|---|---|---|
| run_sweep.sh (attachment 06a2b438) | Sweep 1 | yes |
| run_sweep2.sh + sweep_followup.slurm | Starky CPU reruns | yes |
| run_extras.sh + extras.slurm | Threads, kbw, profile | yes |
| run_extras2.sh + extras2.slurm | Round 2 suites; `faczksim`, `mechbase/map/pend/org` | yes (mechorg 8Gb variant failed twice: empty logs) |
| zk64.slurm (inline only) | 64-core ZK on/off | yes |
| run_gpu.sh + gpu.slurm | GPU baseline | yes |
| run_gpu_diag.sh + gpu_diag.slurm | GPU diagnostics (remove 2^22) | yes |
| run_gpu_prof.sh + gpu_prof.slurm | CUDA start-up / timing tree / Nsight | NO |
| analyze_free.py | log analysis | yes |
| scratchpad/scripts/*.py (parse_e2, analyze_e2, cpuvar, free2, free3) | analysis in sandbox | - |
