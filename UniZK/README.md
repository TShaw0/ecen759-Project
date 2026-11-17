# UniZK Simulator

Simulator for **UniZK**, an accelerator for zero-knowledge proofs (ZKP) with unified hardware and flexible kernel mapping.

> C. Wang and M. Gao, "UniZK: Accelerating Zero-Knowledge Proof with Unified Hardware and Flexible Kernel Mapping," in *Proc. ASPLOS*, 2025.

This repository is also the base for our **ECEN 426 course project**, which reproduces and extends the paper's experiments. See [ECEN 426 Project](#ecen-426-project).

## Contents

- [Getting Started](#getting-started)
- [Running Tests](#running-tests)
- [Notes](#notes)
- [ECEN 426 Project](#ecen-426-project)
- [Third-Party Code](#third-party-code)

## Getting Started

### Prerequisites

| Requirement | Version |
|---|---|
| OS | Recent Linux (Ubuntu 22.04 recommended) |
| Rust | 1.80 |
| g++ | 11.4 |
| cmake | 3.22 |

### Configure the environment

Install g++, cmake, and Rust with the provided script:

```bash
./dependency.sh
```

Alternatively, run UniZK in Docker. This creates and starts a container and configures the requirements; the project files are copied to `/UniZK` inside it:

```bash
./docker.sh
```

### Select the nightly toolchain

Plonky2 requires nightly Rust:

```bash
rustup override set nightly
```

### Build RamSim

RamSim is the memory/compute simulator (an enhanced Ramulator2 that models computation latency and data dependencies).

```bash
cd thirdparty/ramsim
mkdir build && cd build
cmake ..
make -j
```

## Running Tests

Run these from the repository root:

```bash
./run_cpu_test.sh        # CPU baseline
./run_plonky2_test.sh    # Plonky2 applications
./run_starky_test.sh     # Starky and recursive proofs
```

Each run writes a log named after the application (for example `sha256.log`) into the simulation results folder.

### Running on TAMU FASTER

[`faster.slurm`](faster.slurm) follows the [FASTER batch guide](https://hprc.tamu.edu/kb/User-Guides/FASTER/Batch/). It requests one CPU node, one task with 64 CPUs, 248 GB of memory, and 24 hours. These are initial resource estimates; adjust them using `seff JOB_ID` after a completed run.

Run `bash prepare_faster.sh` on a FASTER login node before submitting. It automatically installs minimal nightly Rust in `$SCRATCH/cargo` and `$SCRATCH/rustup` if missing, clones the pinned RamSim dependencies, and runs `cargo fetch` for both manifests in a separate prepared source directory. It downloads without compiling. Follow the printed commands to submit from that prepared directory. Repeat preparation after source or dependency changes. The job uses local CMake dependency sources and Cargo offline mode because compute-node downloads may fail.

Both FASTER scripts default to `nightly-2025-02-01`, replacing the rolling nightly that crashed compiling `cpu_aes_starky` on Rust 1.101.0-nightly (2026-10-04). This pinned build is a compatibility candidate, not a verified author toolchain. Stable Rust cannot replace nightly because the project and Plonky2 use unstable features. Preparation excludes the original root Cargo.lock from its private copy and sets Cargo's incompatible-Rust-version resolver to `fallback`, preferring dependency releases supported by the selected compiler. The job uses the same resolver setting offline. To try another dated nightly, run `UNIZK_RUST_TOOLCHAIN=nightly-YYYY-MM-DD bash prepare_faster.sh` and follow its printed submission commands.

The local `paper.pdf`, page 14, Artifact Appendix A.2/A.3, lists "Rust 1.8", g++ 11.4, Ubuntu 22.04, and CMake 3.22. Appendix A.4 instructs `rustup override set nightly` without pinning a date. The repository prerequisites above list Rust 1.80; the discrepancy means the exact author compiler cannot be established from these sources. The default dated nightly is from before the March 2025 publication and avoids the October 2026 build involved in the observed crash.

Check available modules with `module spider GCC` and `module spider CMake`. The defaults are `GCC/11.3.0` and `CMake`; override with `UNIZK_GCC_MODULE` and `UNIZK_CMAKE_MODULE` if needed. Do not run `dependency.sh` on FASTER: it uses system package installation.

Prepare from the UniZK directory on FASTER, then submit from the directory printed by preparation:

```bash
cd /path/to/ECEN-426-Project/UniZK
bash prepare_faster.sh
# Run the printed cd command before the following submission commands.
sbatch --test-only --account=YOUR_ALLOCATION faster.slurm all
sbatch --account=YOUR_ALLOCATION faster.slurm all
# Optional: run only cpu, plonky2, starky, or unit instead of all.
# Run only the 11 simulations not completed by job 3197669:
sbatch --time=3-00:00:00 faster.slurm remaining
squeue -u "$USER"
```

The default `all` job builds RamSim and runs all three application test scripts sequentially. Library unit tests are skipped unless you explicitly submit `faster.slurm unit`; the original tests are preserved. Any failed build or application command stops the job. Missing cached Cargo dependencies cause an offline error; rerun preparation on the login node. The updated offline workflow has not been validated on a FASTER compute node.

Each job copies the source into `$SCRATCH/unizk-runs/JOB_ID`, where it keeps application logs, suite logs under `logs/`, and remaining traces. This isolates manifest changes and trace deletion from the original checkout and other jobs. Set `UNIZK_RUN_ROOT` to use another results directory outside the source tree, or `UNIZK_SOURCE_DIR` to submit from another directory. The Slurm output is `unizk-JOB_ID.out` in the submission directory. Existing scripts remove some traces and run `cargo clean` as part of their normal workflow.

FASTER [scratch storage](https://hprc.tamu.edu/kb/User-Guides/FASTER/Filesystems_and_Files/) is not backed up. Check `showquota` before large workloads, copy results you need to retain, and remove completed working copies when no longer needed.

## Notes

**Disk space.** Trace files can be very large. Make sure you have enough free space before testing large applications, and clean up the files afterward.

**GPU evaluation.** GPU performance can be measured with the [GPU implementation of Plonky2](https://github.com/sideprotocol/plonky2-gpu/tree/d6430874ae76e6cfc45d995fa3cf8b84fad70404), using the CPU-based application code in the `examples` directory.

The local FASTER runner uses a **hybrid prover**: CUDA runs the coset FFTs and Poseidon Merkle commitments; witness generation, inverse FFTs, quotient evaluation, and FRI remain on the CPU. The pinned upstream `my_prove` quotient kernel hardcodes a different circuit's gate and selector table, so it is not suitable for these Fibonacci/Factorial circuits. These timings are not a reproduction of the paper's full GPU baseline. The previous runner called the unmodified CPU prover; job 3270889's timings should be treated as CPU measurements.

On a FASTER login node, from `UniZK`, run:

```bash
bash run_gpu.sh prepare
sbatch --account=YOUR_ALLOCATION gpu.slurm
```

Keep `gpu_commitment.rs` and `prepare_gpu_examples.py` alongside `run_gpu.sh`. The runner patches only its private checkout. It first generates and verifies small CPU and CUDA proofs for both workloads and requires byte-for-byte agreement. It then runs each workload at 2^20 steps three times, requires at least three completed GPU commitment calls during each proof, and verifies every proof. Build, smoke-test, runtime, or verification failures stop the job. Successful jobs end with a `PASS` summary.

Results are isolated under `gpu_results/JOB_ID/` (or `GPU_OUT` when explicitly set). Each run includes `stdout.txt`, `status.txt`, and sampled GPU memory, and `backend.txt` identifies the backend and toolchain. The GPU log reports actual device buffer allocations even if polling misses a short allocation. Each repetition is a separate process; CUDA setup and transfers inside proving are included in the proof timing. The adapter supports the examples' non-ZK Goldilocks/Poseidon configuration with FRI rate bits 3. The CUDA build and numerical checks require validation on an allocated GPU node.

## ECEN 426 Project

**Goal:** verify that the UniZK results are reproducible on our setup, then extend them with new workloads, configurations, or comparisons.
**Status:** 🚧 In progress

### Reproduction

Follow [Getting Started](#getting-started) and [Running Tests](#running-tests), then record results below.

| Experiment | Metric | UniZK (reported) | Reproduced |
|---|---|---|---|
| _TBD_ | _TBD_ | _TBD_ | _TBD_ |

### Extensions

- [ ] _TBD: additional workloads or circuit sizes (add under `examples/`)_
- [ ] _TBD: modified hardware or memory parameters (via `thirdparty/ramsim`)_
- [ ] _TBD: comparison against additional baselines (e.g. GPU)_

For each extension, add a short writeup covering motivation, setup, and findings, and note any deviations from the paper's numbers (hardware, library versions, seeds).

### Team

- _TBD_

### License

_TBD (e.g. MIT, or "For academic use only, ECEN 426")._

## Third-Party Code

We thank the authors of the following open-source projects.

| Library | Source |
|---|---|
| ecdsa | [plonky2-ecdsa @ bdb6504](https://github.com/0xPolygonZero/plonky2-ecdsa/tree/bdb6504bca250db1548cdcce2407d4e334990c33) |
| imgcrop | [plonky2-zkedit @ d205673](https://github.com/ChickenLover/plonky2-zkedit/tree/d20567361bd405716f6736a88dc263978f267d62) |
| plonky2 | [plonky2 @ 30b4799](https://github.com/0xPolygonZero/plonky2/tree/30b47998262642be54da5acf03dfca31af4d93f7) |
| plonky2v0.1 | [polymerdao/plonky2 @ 4cb0b48](https://github.com/polymerdao/plonky2/tree/4cb0b48df1d227d5461a4c28ed025aaea64e2e62) |
| proto-neural-zkp | [worldcoin/proto-neural-zkp @ b2b514a](https://github.com/worldcoin/proto-neural-zkp/tree/b2b514ac0857fd5e1cb5da9399fcd6020b1730e3) |
| ramsim | Enhanced [Ramulator2 @ b7c7027](https://github.com/CMU-SAFARI/ramulator2/tree/b7c70275f04126c647edb989270cc429776955d1), adding computation latency and data-dependency simulation |
| sha256 | [polymerdao/plonky2-sha256 @ 06d128e](https://github.com/polymerdao/plonky2-sha256/tree/06d128e78ed8d29b21d58294b069e852c1866f8d) |
| sha256-starky | [tumberger/plonky2 @ 474ed82](https://github.com/tumberger/plonky2/tree/474ed82c385b446f89bc18e648b5ad7d5d94ce06) |
