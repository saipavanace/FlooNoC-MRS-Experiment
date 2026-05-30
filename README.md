# FlooNoC Margin Risk Score Experiment Fork

This repository is a research fork of the upstream PULP Platform FlooNoC
repository:

<https://github.com/pulp-platform/FlooNoC>

The original project provides the FlooNoC Network-on-Chip RTL, generators, and
testbenches. This fork adds an experiment framework for measuring a
latency-margin metric, called Margin Risk Score (MRS), while injecting a
controlled RTL-level delay into the NoC. The goal is to show a case where the
functional test still passes, but a risk metric exposes shrinking timing or
latency margin.

The core experiment is:

1. Run a passing FlooNoC test.
2. Increase a controlled RTL throttle inside the router.
3. Keep functional pass rate at 100%.
4. Print MRS in the simulation log.
5. Parse the logs into CSV/JSON.
6. Plot MRS versus injected RTL delay.

## What Changed In This Fork

This fork adds three pieces on top of upstream FlooNoC.

### 1. MRS calculation in the AXI monitor

The metric is implemented in:

- `hw/test/axi_bw_monitor.sv`

The monitor already observed AXI read/write latency. This fork extends it to:

- collect completed read and write transaction latencies,
- compute per-transaction near-miss severity,
- compute CVaR over the worst latency severities,
- print machine-readable `[MRS ...]` log lines,
- optionally convert latency threshold crossings into `$error`.

The main plusargs are:

```text
+MRS_READ_LATENCY_M=<cycles>
+MRS_READ_LATENCY_T=<cycles>
+MRS_WRITE_LATENCY_M=<cycles>
+MRS_WRITE_LATENCY_T=<cycles>
+MRS_CVAR_ALPHA_PCT=<percent>
+MRS_ENABLE_MARGIN_CHECK=<0|1>
```

In make commands, pass these without the leading `+`; the Makefile converts
them into simulator plusargs:

```text
MRS_READ_LATENCY_M=70000
MRS_READ_LATENCY_T=400000
MRS_WRITE_LATENCY_M=70000
MRS_WRITE_LATENCY_T=400000
MRS_CVAR_ALPHA_PCT=1
MRS_ENABLE_MARGIN_CHECK=0
```

### 2. RTL throttle inside the router

The injected delay is in real RTL, not in the testbench traffic generator:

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

Behavior:

- If `FLOO_RTL_THROTTLE_FIXED_DELAY` is nonzero, every eligible transfer is
  delayed by exactly that many cycles.
- If fixed delay is zero and `FLOO_RTL_THROTTLE_MAX_DELAY` is nonzero, each
  eligible transfer gets a pseudo-random delay in `1..MAX_DELAY`.
- The random generator is a simple xorshift32 seeded by
  `FLOO_RTL_THROTTLE_SEED + 17 * InstanceId`.
- There is no probability plusarg. Once throttling is enabled, every eligible
  valid transfer in the selected domain is throttled.
- `FLOO_RTL_THROTTLE_DOMAIN=0` selects all domains.
- In `tb_floo_rob`, domain `1` is the request router and domain `2` is the
  response router. The paper experiment throttles domain `2`.

At the end of simulation the throttle prints lines such as:

```text
[MRS tb_floo_rob.i_floo_rsp_router.gen_output[4].i_rtl_random_throttle][RTLThrottle] enable=1 domain=2 selected_domain=2 domain_match=1 max_delay=0 fixed_delay=112 seed=69 events=3504 added_delay_cycles=392448 handshakes=3504
```

### 3. Regression, parsing, and plotting utilities

The experiment utilities are:

- `util/run_mrs_rob_sweep.sh`
- `util/parse_mrs.py`
- `util/summarize_mrs_runs.py`
- `code.py`

Two exploratory mesh scripts are also included:

- `util/run_mrs_sweep.sh`
- `util/run_mrs_matrix.sh`

The reproduced dataset in this README comes from the ROB sweep. The mesh
scripts are useful for broader traffic studies after the main metric flow is
working.

`util/run_mrs_rob_sweep.sh` runs a 15-point VCS sweep by default. It writes:

```text
logs/mrs_rob_15_vcs/manifest.csv
logs/mrs_rob_15_vcs/mrs_summary.csv
logs/mrs_rob_15_vcs/mrs_summary.json
logs/mrs_rob_15_vcs/paper_data.csv
```

`code.py` plots the newest `logs/**/paper_data.csv` result automatically. If
no regression output exists, it falls back to the embedded 15-run dataset from
the final experiment below.

## Margin Risk Score Definition

For a completed transaction with latency `L`, near-miss threshold `M`, and
failure threshold `T`, the severity is:

```text
severity(L) = 0                         if L < M
severity(L) = (L - M) / (T - M)         if M <= L < T
severity(L) = 1                         if L >= T
```

The MRS for a latency class is the CVaR average of the worst `alpha` percent of
transaction severities:

```text
MRS = average(worst ceil(alpha * N) severities)
```

where `N` is the number of observed transactions. In this implementation
`alpha` is set by `MRS_CVAR_ALPHA_PCT`. For example,
`MRS_CVAR_ALPHA_PCT=1` means the metric averages the worst 1% of observed
transaction severities.

The monitor computes separate read and write MRS values, then reports the block
MRS as:

```text
block_mrs = max(read_mrs, write_mrs)
```

Important log fields:

- `obs`: number of observed completed transactions.
- `near`: number of transactions with severity greater than zero.
- `over_t`: number of transactions whose latency exceeded `T`.
- `max`: maximum observed latency.
- `M`: near-miss threshold.
- `T`: failure threshold.
- `cvar_alpha`: CVaR tail fraction.
- `mrs`: MRS for that latency class.
- `vmd`: cumulative severity mass over near-miss events.

By default, `over_t` is reported but does not fail the test. Set
`MRS_ENABLE_MARGIN_CHECK=1` if threshold crossings should become `$error`.

## Experiment Testbench

The main proof vehicle is:

- `tb_floo_rob`

It is useful because it contains real FlooNoC router RTL and an AXI reorder
checker. This fork adds an `axi_bw_monitor` instance to observe the end-to-end
AXI latency at the ROB testbench boundary.

The final paper-style experiment throttles the response router only:

```text
FLOO_RTL_THROTTLE_DOMAIN=2
```

That delays completions without slowing request injection in the same way.

## Tool Setup

The examples below assume VCS. Set your local Synopsys paths and license
variables before compiling. Do not check site-specific license server values
into the repository.

Example shell setup:

```bash
export VCS_HOME=/path/to/synopsys/vcs
export VCS_ARCH_OVERRIDE=linux
export PATH=$VCS_HOME/bin:$PATH

export DESIGNWARE_HOME=/path/to/synopsys/designware_or_vip
export SNPSLMD_LICENSE_FILE=<your site license setting>
export LM_LICENSE_FILE=<your site license setting>
```

Install or expose Bender. If this repository contains the local `./bender`
binary, the scripts will use it automatically. Otherwise install Bender from
PULP:

```bash
curl --proto '=https' --tlsv1.2 https://pulp-platform.github.io/bender/init -sSf | sh
```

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
  MRS_READ_LATENCY_M=70000 \
  MRS_READ_LATENCY_T=400000 \
  MRS_WRITE_LATENCY_M=70000 \
  MRS_WRITE_LATENCY_T=400000 \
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
[MRS rob_router][ReadLatency] obs=1000 near=41 over_t=0 max=333304 M=70000 T=400000 cvar_alpha=0.01 mrs=0.6936 vmd=17.7147
[MRS rob_router][WriteLatency] obs=1000 near=0 over_t=0 max=6174 M=70000 T=400000 cvar_alpha=0.01 mrs=0.0000 vmd=0.0000
[MRS Summary rob_router] block_mrs=0.6936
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
LOG_DIR=logs/mrs_rob_15_t400_m70k_alpha1_vcs \
COMPILE=1 \
./util/run_mrs_rob_sweep.sh
```

If the binary is already compiled, use:

```bash
LOG_DIR=logs/mrs_rob_15_t400_m70k_alpha1_vcs \
COMPILE=0 \
./util/run_mrs_rob_sweep.sh
```

The default sweep settings are:

```text
TB_DUT=tb_floo_rob
THROTTLE_DOMAIN=2
THROTTLE_SETTINGS="0:0 0:8 0:16 0:24 0:32 0:40 0:48 0:56 0:64 0:72 0:80 0:88 0:96 0:104 0:112"
MRS_READ_LATENCY_M=70000
MRS_READ_LATENCY_T=400000
MRS_WRITE_LATENCY_M=70000
MRS_WRITE_LATENCY_T=400000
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
python3 code.py --output mrs_plot.png --pdf
```

To plot a specific CSV:

```bash
python3 code.py logs/mrs_rob_15_t400_m70k_alpha1_vcs/paper_data.csv \
  --output logs/mrs_rob_15_t400_m70k_alpha1_vcs/mrs_high_range_paper.png \
  --pdf
```

If no logs exist, `code.py` plots the embedded final dataset. This makes the
plot script standalone for paper figure generation.

## Final 15-Run Dataset

This is the final high-range dataset generated in this fork. It shows MRS
rising from low values to the high 0.8 range while the functional pass rate
stays at 100% and no latency crosses `T`.

Experiment configuration:

```text
testbench: tb_floo_rob
M: 70000 cycles
T: 400000 cycles
CVaR alpha: 1%
throttle domain: 2, response router
throttle mode: controlled fixed delay
pass/fail: VCS -exitstatus plus existing functional checker
margin check: reporting only, MRS_ENABLE_MARGIN_CHECK=0
```

| Run | Fixed RTL Delay | MRS | Max Age | Near Miss Events | over_T | Pass Rate | Added RTL Delay Cycles | Dashboard |
|---:|---:|---:|---:|---:|---:|---:|---:|---|
| 1 | 0 | 0.0246 | 94237 | 8 | 0 | 100% | 0 | Healthy |
| 2 | 8 | 0.0413 | 95487 | 12 | 0 | 100% | 28032 | Healthy |
| 3 | 16 | 0.0612 | 95098 | 12 | 0 | 100% | 56064 | Healthy |
| 4 | 24 | 0.0735 | 105434 | 12 | 0 | 100% | 84096 | Healthy |
| 5 | 32 | 0.1161 | 118761 | 28 | 0 | 100% | 112128 | Monitor |
| 6 | 40 | 0.1970 | 146663 | 33 | 0 | 100% | 140160 | Monitor |
| 7 | 48 | 0.2789 | 170930 | 38 | 0 | 100% | 168192 | Monitor |
| 8 | 56 | 0.3070 | 197422 | 21 | 0 | 100% | 196224 | Investigate |
| 9 | 64 | 0.4168 | 224357 | 31 | 0 | 100% | 224256 | Investigate |
| 10 | 72 | 0.5217 | 251382 | 36 | 0 | 100% | 252288 | Investigate |
| 11 | 80 | 0.5656 | 278614 | 36 | 0 | 100% | 280320 | Investigate |
| 12 | 88 | 0.6669 | 309654 | 43 | 0 | 100% | 308352 | Investigate |
| 13 | 96 | 0.6936 | 333304 | 41 | 0 | 100% | 336384 | Investigate |
| 14 | 104 | 0.7889 | 365197 | 34 | 0 | 100% | 364416 | Investigate |
| 15 | 112 | 0.8874 | 392992 | 34 | 0 | 100% | 392448 | Block sign-off |

Main observation:

```text
pass rate stayed at 100%
over_T stayed at 0
MRS increased from 0.0246 to 0.8874
```

This is the intended near-miss result: the binary pass/fail result remains
green, while MRS shows the design moving toward a latency-margin boundary.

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

One common flow is:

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
final dataset is embedded in this README and in `code.py` for reproducible
figure generation.

## License

This fork keeps the upstream licensing structure:

- software sources are Apache-2.0,
- hardware sources are Solderpad Hardware License 0.51,
- upstream license files remain in the repository.

Any new files in this experiment follow the license headers used in the
corresponding source tree.
