# FlooNoC Margin Risk Score Experiment Fork

This repository is a research fork of the upstream PULP Platform FlooNoC
repository:

<https://github.com/pulp-platform/FlooNoC>

The original project provides the FlooNoC Network-on-Chip RTL, generators, and
testbenches. This fork adds an experiment framework for measuring Margin Risk
Score (MRS) while injecting a controlled RTL-level delay into the NoC. The goal
is to show a case where the functional test still passes, but a risk metric
exposes shrinking design margin.

The core experiment is:

1. Run a passing FlooNoC ROB test with 10000 AXI transactions.
2. Increase a controlled RTL throttle inside the response router.
3. Keep functional pass rate at 100%.
4. Print boundary-level MRS values in the simulation log.
5. Parse the logs into CSV/JSON.
6. Plot Max MRS versus injected RTL delay.

## What Changed In This Fork

This fork adds three pieces on top of upstream FlooNoC.

### 1. MRS boundaries

The main monitor is implemented in:

- `hw/test/axi_bw_monitor.sv`

It observes:

- read latency,
- write latency,
- outstanding/in-flight AXI transaction depth.

The ROB occupancy boundary is observed in:

- `hw/tb/tb_floo_rob.sv`

It samples the B-channel reorder buffer occupancy through the ROB testbench
hierarchy. This is intentionally tied to `tb_floo_rob`, because the story is
that response-router throttling backs up completions and fills the reorder
buffer.

The final top-level score is:

```text
Max MRS = max(read_latency_mrs,
              write_latency_mrs,
              outstanding_depth_mrs,
              rob_occupancy_mrs)
```

### 2. RTL throttle inside the router

The injected delay is in real RTL, not in the traffic generator:

- `hw/floo_rtl_random_throttle.sv`
- instantiated from `hw/floo_router.sv`

The throttle sits after the output virtual-channel arbiter and before the
router output ready/valid interface. It is guarded by `ifndef SYNTHESIS`, so it
is a simulation-only fault-injection hook. With synthesis enabled, the router
path bypasses the throttle.

The throttle supports controlled and randomized modes:

```text
+FLOO_RTL_THROTTLE_ENABLE=<0|1>
+FLOO_RTL_THROTTLE_FIXED_DELAY=<cycles>
+FLOO_RTL_THROTTLE_MAX_DELAY=<cycles>
+FLOO_RTL_THROTTLE_SEED=<integer>
+FLOO_RTL_THROTTLE_DOMAIN=<domain>
```

In `tb_floo_rob`, domain `1` is the request router and domain `2` is the
response router. The final experiment throttles domain `2` so completions are
delayed while request injection is not directly slowed by the same hook.

### 3. Regression, parsing, and plotting utilities

The experiment utilities are:

- `util/run_mrs_rob_sweep.sh`
- `util/parse_mrs.py`
- `util/summarize_mrs_runs.py`
- `maxMrs.py`

`util/run_mrs_rob_sweep.sh` runs the 15-point VCS sweep by default. It writes:

```text
logs/mrs_rob_10k_boundary_fix_vcs/manifest.csv
logs/mrs_rob_10k_boundary_fix_vcs/mrs_summary.csv
logs/mrs_rob_10k_boundary_fix_vcs/mrs_summary.json
logs/mrs_rob_10k_boundary_fix_vcs/paper_data.csv
```

`maxMrs.py` plots the newest `logs/**/paper_data.csv` result automatically. If
no regression output exists, it falls back to the embedded 15-run dataset from
the final experiment below.

## MRS Definition

For a boundary observation `x`, near-miss threshold `M`, and failure threshold
`T`, the severity is:

```text
severity(x) = 0                         if x < M
severity(x) = (x - M) / (T - M)         if M <= x < T
severity(x) = 1                         if x >= T
```

Each boundary MRS is the CVaR average of the worst `alpha` percent of observed
severities:

```text
boundary_mrs = average(worst ceil(alpha * N) severities)
```

The final block score is the maximum boundary score:

```text
block_level_mrs = max(boundary_mrs_1, boundary_mrs_2, ..., boundary_mrs_N)
```

The final experiment uses one global alpha for every boundary. Read latency,
write latency, outstanding depth, and ROB occupancy all average the worst 1% of
observed severities.

By default, `over_t` is reported but does not fail the test. Set
`MRS_ENABLE_MARGIN_CHECK=1` if threshold crossings should become `$error`.

## Experiment Testbench

The main proof vehicle is:

- `tb_floo_rob`

The testbench now issues:

```text
5000 reads
5000 writes
10000 total transactions
```

This is larger than the earlier 2000-transaction setup and makes the tail-risk
metric more stable.

## Boundary Configuration

The calibrated values used for the final 15-run sweep are:

Global `alpha` is 1% for every boundary.

| Boundary | M | T |
|---|---:|---:|
| Read latency | 150000 cycles | 1930000 cycles |
| Write latency | 800 cycles | 8000 cycles |
| Outstanding depth | 88 transactions | 132 transactions |
| ROB occupancy | 14 entries | 42 entries |

The thresholds are intentionally reporting thresholds for this experiment. The
final run keeps all `over_t` counts at zero while Max MRS rises from about 0.06
to about 0.79.

## Tool Setup

The examples below assume VCS. Set your local Synopsys paths and license
variables before compiling. Do not check site-specific license server values
into the repository.

```bash
export VCS_HOME=/path/to/synopsys/vcs
export VCS_ARCH_OVERRIDE=linux
export PATH=$VCS_HOME/bin:$PATH

export DESIGNWARE_HOME=/path/to/synopsys/designware_or_vip
export SNPSLMD_LICENSE_FILE=<your site license setting>
export LM_LICENSE_FILE=<your site license setting>
```

Install or expose Bender. If this repository contains the local `./bender`
binary, the scripts will use it automatically.

## Compile

Compile the ROB testbench with VCS:

```bash
make compile-vcs \
  TB_DUT=tb_floo_rob \
  BENDER=./bender \
  VCS=vcs \
  VLOGAN=vlogan \
  VCS_PARAMS=-full64
```

`VCS_PARAMS=-full64` is needed on installations where only the `linux64` VCS
backend is present.

## Run One Test

Run one controlled throttle point:

```bash
mkdir -p logs/single

make run-vcs-batch \
  TB_DUT=tb_floo_rob \
  MRS_READ_LATENCY_M=150000 \
  MRS_READ_LATENCY_T=1930000 \
  MRS_WRITE_LATENCY_M=800 \
  MRS_WRITE_LATENCY_T=8000 \
  MRS_OUTSTANDING_M=88 \
  MRS_OUTSTANDING_T=132 \
  MRS_ROB_OCCUPANCY_M=14 \
  MRS_ROB_OCCUPANCY_T=42 \
  MRS_CVAR_ALPHA_PCT=1 \
  MRS_ENABLE_MARGIN_CHECK=0 \
  FLOO_RTL_THROTTLE_ENABLE=1 \
  FLOO_RTL_THROTTLE_FIXED_DELAY=96 \
  FLOO_RTL_THROTTLE_MAX_DELAY=0 \
  FLOO_RTL_THROTTLE_DOMAIN=2 \
  FLOO_RTL_THROTTLE_SEED=1 \
  > logs/single/tb_floo_rob_delay96.log 2>&1
```

Inspect the MRS lines:

```bash
rg "\\[MRS" logs/single/tb_floo_rob_delay96.log
```

Expected line shape:

```text
[MRS rob_router][ReadLatency] obs=5000 near=80 over_t=0 max=1620853 M=150000 T=1930000 cvar_alpha=0.01 mrs=0.5366 vmd=31.6375
[MRS rob_router][WriteLatency] obs=5000 near=4983 over_t=0 max=6174 M=800 T=8000 cvar_alpha=0.01 mrs=0.6562 vmd=1421.0683
[MRS rob_router][OutstandingDepth] obs=1710348 near=367566 over_t=0 max=125 M=88 T=132 cvar_alpha=0.01 mrs=0.5610 vmd=38306.1200
[MRS rob_router][RobOccupancy] obs=1710348 near=651137 over_t=0 max=37 M=14 T=42 cvar_alpha=0.01 mrs=0.5480 vmd=162784.2500
[MRS Summary rob_router] block_mrs=0.6562
```

Parse one log:

```bash
util/parse_mrs.py logs/single/tb_floo_rob_delay96.log \
  --csv logs/single/mrs_summary.csv \
  --json logs/single/mrs_summary.json
```

## Run The 15-Point Regression

The default sweep reproduces the final dataset in this README:

```bash
LOG_DIR=logs/mrs_rob_10k_boundary_fix_vcs \
COMPILE=1 \
./util/run_mrs_rob_sweep.sh
```

If the binary is already compiled, use:

```bash
LOG_DIR=logs/mrs_rob_10k_boundary_fix_vcs \
COMPILE=0 \
./util/run_mrs_rob_sweep.sh
```

The default sweep settings are:

```text
TB_DUT=tb_floo_rob
THROTTLE_DOMAIN=2
THROTTLE_SETTINGS="0:0 0:8 0:16 0:24 0:32 0:40 0:48 0:56 0:64 0:72 0:80 0:88 0:96 0:104 0:112"
MRS_READ_LATENCY_M=150000
MRS_READ_LATENCY_T=1930000
MRS_WRITE_LATENCY_M=800
MRS_WRITE_LATENCY_T=8000
MRS_OUTSTANDING_M=88
MRS_OUTSTANDING_T=132
MRS_ROB_OCCUPANCY_M=14
MRS_ROB_OCCUPANCY_T=42
MRS_CVAR_ALPHA_PCT=1
MRS_ENABLE_MARGIN_CHECK=0
```

Each `THROTTLE_SETTINGS` entry is:

```text
max_delay:fixed_delay
```

For controlled experiments, use `0:<fixed_delay>`. For randomized experiments,
use `<max_delay>:0`.

## Plot Results

After a regression, this command finds the newest `paper_data.csv` under
`logs/` and plots it:

```bash
python3 maxMrs.py --output mrs_plot.png --pdf
```

To plot a specific CSV:

```bash
python3 maxMrs.py logs/mrs_rob_10k_boundary_fix_vcs/paper_data.csv \
  --output logs/mrs_rob_10k_boundary_fix_vcs/mrs_multi_boundary_paper.png \
  --pdf
```

The plot shows Max MRS and functional pass rate. The individual boundary MRS
values remain in `paper_data.csv` and in the table below.

## Final 15-Run Dataset

This is the final multi-boundary dataset generated in this fork. It shows Max
MRS rising from low values to the 0.8 range while the functional pass rate stays
at 100% and no boundary crosses `T`.

| Run | Fixed RTL Delay | Read MRS | Write MRS | Outstanding MRS | ROB MRS | Max MRS | Read Max | Write Max | Max Outstanding | Max ROB | over_T | Pass Rate | Added RTL Delay Cycles | Dashboard |
|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---|
| 1 | 0 | 0.0550 | 0.0010 | 0.0000 | 0.0100 | 0.0550 | 469018 | 854 | 88 | 17 | 0 | 100% | 0 | Healthy |
| 2 | 8 | 0.0740 | 0.0080 | 0.0160 | 0.0260 | 0.0740 | 479533 | 910 | 91 | 18 | 0 | 100% | 140424 | Healthy |
| 3 | 16 | 0.1120 | 0.0230 | 0.0450 | 0.0510 | 0.1120 | 488856 | 1095 | 94 | 19 | 0 | 100% | 280848 | Monitor |
| 4 | 24 | 0.1280 | 0.0520 | 0.0880 | 0.0850 | 0.1280 | 541172 | 1350 | 97 | 20 | 0 | 100% | 421272 | Monitor |
| 5 | 32 | 0.1710 | 0.0960 | 0.1380 | 0.1260 | 0.1710 | 617859 | 1775 | 100 | 22 | 0 | 100% | 561696 | Monitor |
| 6 | 40 | 0.2290 | 0.1540 | 0.1970 | 0.1720 | 0.2290 | 743052 | 2310 | 104 | 24 | 0 | 100% | 702120 | Monitor |
| 7 | 48 | 0.2740 | 0.2180 | 0.2480 | 0.2180 | 0.2740 | 804301 | 2875 | 107 | 26 | 0 | 100% | 842544 | Monitor |
| 8 | 56 | 0.3190 | 0.2870 | 0.3020 | 0.2690 | 0.3190 | 1009648 | 3420 | 110 | 28 | 0 | 100% | 982968 | Investigate |
| 9 | 64 | 0.3860 | 0.3550 | 0.3560 | 0.3230 | 0.3860 | 1147649 | 3898 | 113 | 30 | 0 | 100% | 1123392 | Investigate |
| 10 | 72 | 0.4460 | 0.4310 | 0.4140 | 0.3810 | 0.4460 | 1269638 | 4430 | 116 | 32 | 0 | 100% | 1263816 | Investigate |
| 11 | 80 | 0.5090 | 0.5040 | 0.4620 | 0.4340 | 0.5090 | 1421823 | 5065 | 119 | 34 | 0 | 100% | 1404240 | Investigate |
| 12 | 88 | 0.5740 | 0.5780 | 0.5160 | 0.4890 | 0.5780 | 1512820 | 5688 | 122 | 36 | 0 | 100% | 1544664 | Investigate |
| 13 | 96 | 0.6320 | 0.6460 | 0.5610 | 0.5480 | 0.6460 | 1620853 | 6235 | 125 | 37 | 0 | 100% | 1685088 | Investigate |
| 14 | 104 | 0.6910 | 0.7180 | 0.6110 | 0.6070 | 0.7180 | 1753925 | 6760 | 128 | 39 | 0 | 100% | 1825512 | Investigate |
| 15 | 112 | 0.7480 | 0.7860 | 0.6680 | 0.6640 | 0.7860 | 1928008 | 7218 | 131 | 40 | 0 | 100% | 1965936 | Investigate |

Main observation:

```text
pass rate stayed at 100%
all over_T counts stayed at 0
Max MRS increased from 0.0550 to 0.7860
```

This is the intended near-miss result: the binary pass/fail result remains
green, while MRS shows the design moving toward latency, queueing, and ROB
occupancy margin boundaries.

## Why MRS Is Not Perfectly Monotonic

The configured throttle delay is monotonic, but MRS is not guaranteed to be
strictly monotonic point by point. The throttle is inside the router ready/valid
path, so it changes arbitration timing, backpressure timing, and which
transactions enter the worst CVaR tail. The expected behavior is an increasing
trend, not a mathematical guarantee that every adjacent point increases.

For paper plots, show the measured MRS points and, when useful, a trend line.

## Pushing This Fork As A Separate GitHub Repository

To publish this fork as a separate repository, create a new empty GitHub
repository, then point this local checkout at it.

```bash
git remote -v
git remote rename origin upstream
git remote add origin git@github.com:<your-user-or-org>/<new-repo>.git
git push -u origin <your-branch>
```

Keep `upstream` pointing at `pulp-platform/FlooNoC` if you want to preserve the
relationship to the original project.

The existing `.gitignore` excludes VCS work directories, generated logs, CSVs,
and generated images. This keeps the GitHub repository source-focused. The
final dataset is embedded in this README and in `maxMrs.py` for reproducible
figure generation.

## Citation

The README and scripts now document the full MRS experiment flow in this fork:
global-alpha multi-boundary MRS, 10000-transaction `tb_floo_rob` traffic,
controlled RTL throttling, parsed CSV output, and Max-MRS plotting. For
citations, keep the software citation for this fork separate from the upstream
FlooNoC paper citation.

BibTeX for this repository:

```bibtex
@software{floonoc_mrs_fork_2026,
  author = {{ETH Zurich and University of Bologna}},
  title = {FlooNoC Margin Risk Score Experiment Fork},
  year = {2026},
  url = {git@gitlab.arteris.com:hardware/hw-ncr.git},
  note = {Branch: Ncore3.7/develop, accessed 2026-06-01}
}
```

BibTeX for the upstream FlooNoC paper:

```bibtex
@article{fischer2023floonoc,
  author = {Fischer, Tim and Rogenmoser, Michael and Cavalcante, Matheus and Gurkaynak, Frank and Benini, Luca},
  title = {FlooNoC: A Multi-Tb/s Wide NoC for Heterogeneous AXI4 Traffic},
  journal = {IEEE Micro},
  year = {2023},
  doi = {10.1109/MDAT.2023.3306720},
  url = {https://ieeexplore.ieee.org/document/10225380}
}
```

## License

This fork preserves the upstream FlooNoC license headers. See `LICENSE` for the
full license text.
