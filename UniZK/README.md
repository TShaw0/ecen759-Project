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

## Notes

**Disk space.** Trace files can be very large. Make sure you have enough free space before testing large applications, and clean up the files afterward.

**GPU evaluation.** GPU performance can be measured with the [GPU implementation of Plonky2](https://github.com/sideprotocol/plonky2-gpu/tree/d6430874ae76e6cfc45d995fa3cf8b84fad70404), using the CPU-based application code in the `examples` directory.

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