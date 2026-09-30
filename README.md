# ECEN-426-Project
 
Reproduction and extension of the experimental results from **UniZK**.
 
This repository recreates the core experiments reported in the UniZK paper and
extends them with additional benchmarks, configurations, and analyses not
covered in the original work.
 
C. Wang and M. Gao, ``UniZK: Accelerating zero-knowledge proof with unified hardware and flexible kernel mapping,'' in Proc. ASPLOS, 2025.
 
## Overview
 
- **Goal:** Verify that the original UniZK results are reproducible on our
  setup, then push beyond them (new workloads, hardware, parameter ranges,
  or comparisons against additional baselines).
- **Course:** ECEN 426
- **Status:** 🚧 In progress
## Repository Structure
 
```
ECEN-426-Project/
├── src/                # Core implementation / experiment code
├── configs/            # Experiment configuration files
├── scripts/            # Setup, run, and data-processing scripts
├── data/                # Input datasets / circuits / workloads
├── results/             # Raw and processed output (logs, CSVs, plots)
├── docs/                # Notes, writeups, extended analysis
└── README.md
```
 
*(Update this tree to match the repo's actual layout as it develops.)*
 
## Setup
 
### Prerequisites
 
- TODO: language/runtime (e.g. Rust, Python 3.x, Node.js) and version
- TODO: any ZK toolchains/libraries used by UniZK (e.g. circom, snarkjs,
  arkworks, halo2, gnark, etc.)
- TODO: hardware requirements (CPU/GPU, RAM) if relevant to timing results
### Installation
 
```bash
git clone https://github.com/<your-org-or-user>/ECEN-426-Project.git
cd ECEN-426-Project
 
# TODO: dependency installation, e.g.
# pip install -r requirements.txt
# cargo build --release
```
 
## Reproducing the Original Results
 
1. TODO: Download/prepare the datasets or circuits used in UniZK.
2. TODO: Run the baseline experiment script(s):
```bash
   # example
   ./scripts/run_baseline.sh
```
3. TODO: Point to where output is written (e.g. `results/baseline/`) and how
   it compares to the numbers reported in the paper.
| Experiment | Metric | UniZK (reported) | Reproduced |
|---|---|---|---|
| TODO | TODO | TODO | TODO |
 
## Extensions
 
Beyond reproduction, this project explores:
 
- [ ] TODO: e.g. additional proof systems / backends compared against UniZK
- [ ] TODO: e.g. larger or different circuit sizes / workloads
- [ ] TODO: e.g. different hardware (multi-core, GPU) scaling analysis
- [ ] TODO: e.g. alternative datasets not used in the original paper
Each extension lives in its own subfolder under `src/` or `docs/`, with a
short writeup explaining the motivation, setup, and findings.
 
## Running Extended Experiments
 
```bash
# TODO: example command(s) for the new experiments
./scripts/run_extension_<name>.sh
```
 
## Results
 
Summarized findings and plots go here (or link to `docs/results.md` /
`results/`). Include:
 
- Comparison plots (baseline vs. reproduced vs. extended)
- Discussion of any deviations from the original paper's numbers and likely
  causes (hardware differences, library versions, randomness/seeds, etc.)
## Team / Contributors
 
- TODO: Name(s)
## Acknowledgments
 
This work builds directly on the UniZK paper. All original ideas and results
being reproduced are credited to its authors; see the citation above.
 
## License
 
TODO: choose a license (e.g. MIT) or state "For academic use only — ECEN 426."