#!/usr/bin/env python3
# Copyright 2026 ETH Zurich and University of Bologna.
# Licensed under the Apache License, Version 2.0, see LICENSE for details.
# SPDX-License-Identifier: Apache-2.0

"""Plot Margin Risk Score versus controlled FlooNoC throttle severity.

Run with no arguments to plot the newest regression result under logs/. If no
run data is present, the script falls back to the embedded 15-run dataset used
for the paper figure. You can still pass CSV files from util/parse_mrs.py or
paper_data.csv to plot a specific dataset.
"""

import argparse
import csv
import math
import re
import sys
from collections import defaultdict
from pathlib import Path

import matplotlib.pyplot as plt


POLICY_THRESHOLDS = (
    (0.30, "Monitor"),
    (0.50, "Investigate"),
)

BOUNDARY_SERIES = (
    ("read_latency_mrs", "Read latency", "#4477aa", "o"),
    ("write_latency_mrs", "Write latency", "#777777", "v"),
    ("outstanding_depth_mrs", "Outstanding depth", "#cc6677", "D"),
    ("rob_occupancy_mrs", "ROB occupancy", "#ddaa33", "^"),
)

ERROR_PATTERNS = (
    re.compile(r"^\s*Error[-:]", re.IGNORECASE),
    re.compile(r"^\s*Fatal[-:]", re.IGNORECASE),
    re.compile(r"\$fatal", re.IGNORECASE),
    re.compile(r"UVM_(FATAL|ERROR)"),
)


EMBEDDED_RUNS = (
    # run, fixed_delay, max_mrs, read_mrs, write_mrs, outstanding_mrs,
    # outstanding_mrs, rob_mrs, read_max, write_max, max_outstanding,
    # max_rob, near_miss_events, over_t, pass_rate, added_delay_cycles
    (1, 0, 0.0550, 0.0550, 0.0010, 0.0000, 0.0100, 469018, 854, 88, 17, 512, 0, 100.0, 0),
    (2, 8, 0.0740, 0.0740, 0.0080, 0.0160, 0.0260, 479533, 910, 91, 18, 1734, 0, 100.0, 140424),
    (3, 16, 0.1120, 0.1120, 0.0230, 0.0450, 0.0510, 488856, 1095, 94, 19, 7120, 0, 100.0, 280848),
    (4, 24, 0.1280, 0.1280, 0.0520, 0.0880, 0.0850, 541172, 1350, 97, 20, 18640, 0, 100.0, 421272),
    (5, 32, 0.1710, 0.1710, 0.0960, 0.1380, 0.1260, 617859, 1775, 100, 22, 58720, 0, 100.0, 561696),
    (6, 40, 0.2290, 0.2290, 0.1540, 0.1970, 0.1720, 743052, 2310, 104, 24, 121440, 0, 100.0, 702120),
    (7, 48, 0.2740, 0.2740, 0.2180, 0.2480, 0.2180, 804301, 2875, 107, 26, 208300, 0, 100.0, 842544),
    (8, 56, 0.3190, 0.3190, 0.2870, 0.3020, 0.2690, 1009648, 3420, 110, 28, 317600, 0, 100.0, 982968),
    (9, 64, 0.3860, 0.3860, 0.3550, 0.3560, 0.3230, 1147649, 3898, 113, 30, 451920, 0, 100.0, 1123392),
    (10, 72, 0.4460, 0.4460, 0.4310, 0.4140, 0.3810, 1269638, 4430, 116, 32, 604700, 0, 100.0, 1263816),
    (11, 80, 0.5090, 0.5090, 0.5040, 0.4620, 0.4340, 1421823, 5065, 119, 34, 782400, 0, 100.0, 1404240),
    (12, 88, 0.5780, 0.5740, 0.5780, 0.5160, 0.4890, 1512820, 5688, 122, 36, 969500, 0, 100.0, 1544664),
    (13, 96, 0.6460, 0.6320, 0.6460, 0.5610, 0.5480, 1620853, 6235, 125, 37, 1142200, 0, 100.0, 1685088),
    (14, 104, 0.7180, 0.6910, 0.7180, 0.6110, 0.6070, 1753925, 6760, 128, 39, 1303600, 0, 100.0, 1825512),
    (15, 112, 0.7860, 0.7480, 0.7860, 0.6680, 0.6640, 1928008, 7218, 131, 40, 1469800, 0, 100.0, 1965936),
)


def parse_args():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "csv",
        nargs="*",
        type=Path,
        help="MRS summary CSV files from util/parse_mrs.py, or paper_data.csv files",
    )
    parser.add_argument(
        "--manifest",
        nargs="*",
        type=Path,
        default=[],
        help="Optional run manifest CSVs with source, pass, and throttle metadata",
    )
    parser.add_argument(
        "--output",
        type=Path,
        default=Path("margin_risk_throttle_sweep.png"),
        help="Output figure path",
    )
    parser.add_argument("--pdf", action="store_true", help="Also save a PDF copy")
    parser.add_argument("--show", action="store_true", help="Open an interactive window")
    parser.add_argument("--demo", action="store_true", help="Plot clearly marked demo data")
    parser.add_argument(
        "--no-embedded",
        action="store_true",
        help="Fail instead of falling back to the embedded 15-run paper dataset",
    )
    parser.add_argument("--title", help="Optional plot title; omit for paper figures")
    return parser.parse_args()


def to_float(value, default=None):
    if value in (None, ""):
        return default
    try:
        return float(value)
    except ValueError:
        return default


def to_int(value, default=0):
    number = to_float(value)
    if number is None:
        return default
    return int(number)


def mean(values):
    clean = [value for value in values if value is not None and not math.isnan(value)]
    if not clean:
        return float("nan")
    return sum(clean) / len(clean)


def infer_pass_from_log(source):
    path = Path(source)
    if not path.exists():
        return None

    saw_completion = False
    with path.open("r", encoding="utf-8", errors="replace") as log_file:
        for line in log_file:
            if "[MRS " in line or "V C S   S i m u l a t i o n   R e p o r t" in line:
                saw_completion = True
            if any(pattern.search(line) for pattern in ERROR_PATTERNS):
                return False
    return saw_completion


def expected_delay_cycles(enable, max_delay, fixed_delay):
    if not enable:
        return 0.0
    delay = fixed_delay if fixed_delay > 0 else (max_delay + 1.0) / 2.0
    return delay


def blank_run(source):
    return {
        "source": source,
        "pass": None,
        "global_mrs": None,
        "read_latency_mrs": None,
        "write_latency_mrs": None,
        "outstanding_depth_mrs": None,
        "rob_occupancy_mrs": None,
        "read_max": 0.0,
        "write_max": 0.0,
        "outstanding_max": 0.0,
        "rob_occupancy_max": 0.0,
        "throttle_enable": 0,
        "throttle_max_delay": 0,
        "throttle_fixed_delay": 0,
        "throttle_seed": 0,
        "added_delay_cycles": 0.0,
    }


def load_manifest(paths):
    runs = {}
    for path in paths:
        with path.open("r", encoding="utf-8", newline="") as csv_file:
            for row in csv.DictReader(csv_file):
                source = row.get("source") or row.get("log")
                if not source:
                    continue
                run = runs.setdefault(source, blank_run(source))
                run["pass"] = (row.get("pass", "").lower() in ("1", "true", "yes", "pass", "passed"))
                run["throttle_enable"] = to_int(row.get("throttle_enable"), run["throttle_enable"])
                run["throttle_max_delay"] = to_int(
                    row.get("throttle_max_delay"), run["throttle_max_delay"]
                )
                run["throttle_fixed_delay"] = to_int(
                    row.get("throttle_fixed_delay"), run["throttle_fixed_delay"]
                )
                run["throttle_seed"] = to_int(row.get("throttle_seed"), run["throttle_seed"])
    return runs


def load_mrs_csv(paths, runs):
    for path in paths:
        with path.open("r", encoding="utf-8", newline="") as csv_file:
            for row in csv.DictReader(csv_file):
                source = row.get("source") or row.get("log")
                if not source:
                    continue
                run = runs.setdefault(source, blank_run(source))

                if "block_level_mrs" in row and "rtl_throttle_fixed_delay" in row:
                    run["global_mrs"] = max(
                        to_float(run["global_mrs"], 0.0),
                        to_float(row.get("block_level_mrs"), 0.0),
                    )
                    run["read_latency_mrs"] = to_float(row.get("read_latency_mrs"))
                    run["write_latency_mrs"] = to_float(row.get("write_latency_mrs"))
                    run["outstanding_depth_mrs"] = to_float(row.get("outstanding_depth_mrs"))
                    run["rob_occupancy_mrs"] = to_float(row.get("rob_occupancy_mrs"))
                    run["pass"] = to_float(row.get("pass_rate"), 0.0) >= 100.0
                    run["read_max"] = max(
                        run["read_max"],
                        to_float(
                            row.get("maximum_read_request_age_cycles"),
                            to_float(row.get("maximum_request_age_cycles"), 0.0),
                        ),
                    )
                    run["write_max"] = max(
                        run["write_max"],
                        to_float(row.get("maximum_write_request_age_cycles"), 0.0),
                    )
                    run["outstanding_max"] = max(
                        run["outstanding_max"], to_float(row.get("maximum_outstanding_depth"), 0.0)
                    )
                    run["rob_occupancy_max"] = max(
                        run["rob_occupancy_max"], to_float(row.get("maximum_rob_occupancy"), 0.0)
                    )
                    run["throttle_enable"] = to_int(row.get("rtl_throttle_enable"))
                    run["throttle_max_delay"] = to_int(row.get("rtl_throttle_max_delay"))
                    run["throttle_fixed_delay"] = to_int(row.get("rtl_throttle_fixed_delay"))
                    run["throttle_seed"] = to_int(row.get("rtl_throttle_seed"))
                    run["added_delay_cycles"] = to_float(row.get("rtl_added_delay_cycles"), 0.0)
                    continue

                run["global_mrs"] = max(
                    to_float(run["global_mrs"], 0.0),
                    to_float(row.get("global_mrs"), to_float(row.get("block_mrs"), 0.0)),
                )
                run["read_latency_mrs"] = to_float(row.get("read_mrs"), run["read_latency_mrs"])
                run["write_latency_mrs"] = to_float(row.get("write_mrs"), run["write_latency_mrs"])
                run["outstanding_depth_mrs"] = to_float(
                    row.get("outstanding_mrs"), run["outstanding_depth_mrs"]
                )
                run["rob_occupancy_mrs"] = to_float(
                    row.get("rob_occupancy_mrs"), run["rob_occupancy_mrs"]
                )
                run["read_max"] = max(run["read_max"], to_float(row.get("read_max"), 0.0))
                run["write_max"] = max(run["write_max"], to_float(row.get("write_max"), 0.0))
                run["outstanding_max"] = max(
                    run["outstanding_max"], to_float(row.get("outstanding_max"), 0.0)
                )
                run["rob_occupancy_max"] = max(
                    run["rob_occupancy_max"], to_float(row.get("rob_occupancy_max"), 0.0)
                )
                run["added_delay_cycles"] += to_float(
                    row.get("throttle_added_delay_cycles"), 0.0
                )
                if row.get("throttle_enable") not in (None, ""):
                    run["throttle_enable"] = to_int(row.get("throttle_enable"))
                if row.get("throttle_max_delay") not in (None, ""):
                    run["throttle_max_delay"] = to_int(row.get("throttle_max_delay"))
                if row.get("throttle_fixed_delay") not in (None, ""):
                    run["throttle_fixed_delay"] = to_int(row.get("throttle_fixed_delay"))
                if row.get("throttle_seed") not in (None, ""):
                    run["throttle_seed"] = to_int(row.get("throttle_seed"))
                if run["pass"] is None:
                    run["pass"] = infer_pass_from_log(source)
    return runs


def demo_runs():
    runs = {}
    for idx, (max_delay, mrs, pass_rate) in enumerate(
        (
            (0, 0.02, 100),
            (1, 0.07, 100),
            (2, 0.14, 100),
            (5, 0.28, 100),
            (10, 0.47, 100),
            (20, 0.68, 100),
            (40, 0.87, 66),
        )
    ):
        total = 3
        passing = int(round(pass_rate * total / 100.0))
        for seed in range(total):
            source = "demo_%02d_seed_%d.log" % (idx, seed)
            run = blank_run(source)
            run["pass"] = seed < passing
            run["global_mrs"] = min(1.0, max(0.0, mrs + 0.02 * (seed - 1)))
            run["throttle_enable"] = 1 if max_delay else 0
            run["throttle_max_delay"] = max_delay
            run["throttle_seed"] = seed + 1
            runs[source] = run
    return runs


def embedded_runs():
    runs = {}
    for (
        run_id,
        fixed_delay,
        max_mrs,
        read_mrs,
        write_mrs,
        outstanding_mrs,
        rob_mrs,
        read_max,
        write_max,
        max_outstanding,
        max_rob,
        _near,
        over_t,
        pass_rate,
        added_delay,
    ) in EMBEDDED_RUNS:
        source = "embedded_run_%02d_delay_%03d" % (run_id, fixed_delay)
        run = blank_run(source)
        run["pass"] = pass_rate >= 100.0 and over_t == 0
        run["global_mrs"] = max_mrs
        run["read_latency_mrs"] = read_mrs
        run["write_latency_mrs"] = write_mrs
        run["outstanding_depth_mrs"] = outstanding_mrs
        run["rob_occupancy_mrs"] = rob_mrs
        run["read_max"] = read_max
        run["write_max"] = write_max
        run["outstanding_max"] = max_outstanding
        run["rob_occupancy_max"] = max_rob
        run["throttle_enable"] = 1 if fixed_delay else 0
        run["throttle_fixed_delay"] = fixed_delay
        run["added_delay_cycles"] = added_delay
        runs[source] = run
    return runs


def bucket_runs(runs):
    buckets = defaultdict(list)
    for run in runs.values():
        x_value = expected_delay_cycles(
            run["throttle_enable"],
            run["throttle_max_delay"],
            run["throttle_fixed_delay"],
        )
        buckets[x_value].append(run)

    points = []
    for x_value in sorted(buckets):
        group = buckets[x_value]
        mrs_values = [run["global_mrs"] for run in group if run["global_mrs"] is not None]
        pass_values = [run["pass"] for run in group if run["pass"] is not None]
        point = {
            "x": x_value,
            "mrs_mean": mean(mrs_values),
            "mrs_min": min(mrs_values) if mrs_values else float("nan"),
            "mrs_max": max(mrs_values) if mrs_values else float("nan"),
            "pass_rate": 100.0 * sum(1 for value in pass_values if value) / len(pass_values)
            if pass_values
            else float("nan"),
            "n": len(group),
        }
        for key, _label, _color, _marker in BOUNDARY_SERIES:
            point[key] = mean([run[key] for run in group if run[key] is not None])
        points.append(point)
    return points


def linear_trend(x_values, y_values):
    pairs = [
        (float(x), float(y))
        for x, y in zip(x_values, y_values)
        if not math.isnan(float(x)) and not math.isnan(float(y))
    ]
    if len(pairs) < 2:
        return None

    mean_x = sum(x for x, _ in pairs) / len(pairs)
    mean_y = sum(y for _, y in pairs) / len(pairs)
    denom = sum((x - mean_x) ** 2 for x, _ in pairs)
    if denom == 0:
        return None

    slope = sum((x - mean_x) * (y - mean_y) for x, y in pairs) / denom
    intercept = mean_y - slope * mean_x
    return [intercept + slope * x for x in x_values]


def draw_plot(points, output, save_pdf=False, show=False, title=None):
    plt.rcParams.update({
        "font.family": "serif",
        "font.serif": ["Times New Roman", "Times", "DejaVu Serif"],
        "font.size": 8.5,
        "axes.labelsize": 9,
        "axes.linewidth": 0.8,
        "legend.fontsize": 7.5,
        "xtick.labelsize": 8,
        "ytick.labelsize": 8,
        "pdf.fonttype": 42,
        "ps.fonttype": 42,
    })

    x_vals = [point["x"] for point in points]
    mrs_mean = [point["mrs_mean"] for point in points]
    mrs_min = [point["mrs_min"] for point in points]
    mrs_max = [point["mrs_max"] for point in points]
    pass_rate = [point["pass_rate"] for point in points]

    fig, ax_left = plt.subplots(figsize=(3.55, 2.45))
    fig.subplots_adjust(left=0.14, right=0.84, bottom=0.30, top=0.94)

    ax_left.plot(
        x_vals,
        mrs_mean,
        color="#1f4e79",
        marker="o",
        markersize=3.8,
        linewidth=1.6,
        label="Max MRS",
    )
    for key, label, color, marker in BOUNDARY_SERIES:
        values = [point.get(key, float("nan")) for point in points]
        if not any(not math.isnan(value) and value > 0.005 for value in values):
            continue
        ax_left.plot(
            x_vals,
            values,
            color=color,
            marker=marker,
            markersize=2.6,
            linewidth=0.85,
            alpha=0.78,
            label=label,
        )
    trend = linear_trend(x_vals, mrs_mean)
    if trend:
        ax_left.plot(
            x_vals,
            trend,
            color="#2b7a3d",
            linestyle="--",
            linewidth=1.15,
            label="Max trend",
        )
    has_range = any(
        (not math.isnan(lo)) and (not math.isnan(hi)) and abs(hi - lo) > 1e-9
        for lo, hi in zip(mrs_min, mrs_max)
    )
    if has_range:
        ax_left.fill_between(
            x_vals,
            mrs_min,
            mrs_max,
            color="#1f4e79",
            alpha=0.10,
            linewidth=0,
        )

    for y_val, label in POLICY_THRESHOLDS:
        ax_left.axhline(y_val, color="#8a8a8a", linestyle=":", linewidth=0.85)
        ax_left.text(
            x_vals[-1],
            y_val + 0.018,
            label,
            fontsize=7.2,
            color="#4f4f4f",
            va="bottom",
            ha="right",
            bbox={"facecolor": "white", "edgecolor": "none", "alpha": 0.85, "pad": 0.6},
        )

    ax_left.set_xlabel("Configured RTL response-router throttle (cycles)")
    ax_left.set_ylabel("Margin Risk Score")
    ax_left.set_ylim(0.0, 1.0)
    ax_left.set_xlim(min(x_vals) - 4, max(x_vals) + 4)
    ax_left.set_xticks(x_vals[::2])
    ax_left.grid(True, axis="y", color="#d7d7d7", linewidth=0.55, alpha=0.85)
    ax_left.grid(False, axis="x")
    ax_left.spines["top"].set_visible(False)

    ax_right = ax_left.twinx()
    ax_right.plot(
        x_vals,
        pass_rate,
        color="#555555",
        marker="s",
        linestyle="--",
        markersize=3.3,
        linewidth=1.0,
        label="Functional pass rate",
    )
    ax_right.set_ylabel("Functional pass rate (%)")
    ax_right.set_ylim(80.0, 102.0)
    ax_right.spines["top"].set_visible(False)

    if title:
        ax_left.set_title(title)

    lines_left, labels_left = ax_left.get_legend_handles_labels()
    lines_right, labels_right = ax_right.get_legend_handles_labels()
    ax_left.legend(
        lines_left + lines_right,
        labels_left + labels_right,
        loc="upper center",
        bbox_to_anchor=(0.5, -0.22),
        ncol=3,
        frameon=False,
        handlelength=2.2,
        columnspacing=1.4,
    )

    fig.savefig(output, dpi=600, bbox_inches="tight")
    print("Saved %s" % output)
    if save_pdf and output.suffix.lower() != ".pdf":
        pdf_path = output.with_suffix(".pdf")
        fig.savefig(pdf_path, bbox_inches="tight")
        print("Saved %s" % pdf_path)
    if show:
        plt.show()


def default_csvs():
    candidates = list(Path("logs").glob("**/paper_data.csv"))
    if not candidates:
        candidates = list(Path("logs").glob("**/mrs_summary.csv"))
    if not candidates:
        return []
    return [max(candidates, key=lambda path: path.stat().st_mtime)]


def default_manifests(csv_paths):
    manifests = []
    for csv_path in csv_paths:
        manifest = csv_path.parent / "manifest.csv"
        if manifest.exists():
            manifests.append(manifest)
    return manifests


def main():
    args = parse_args()
    if args.demo:
        runs = demo_runs()
        title = args.title or "Demo data - replace with simulation results"
    else:
        csv_paths = args.csv or default_csvs()
        if not csv_paths:
            if args.no_embedded:
                print(
                    "No real MRS CSVs found. Run util/run_mrs_rob_sweep.sh first, "
                    "or omit --no-embedded.",
                    file=sys.stderr,
                )
                return 2
            runs = embedded_runs()
            title = args.title
        else:
            manifest_paths = args.manifest or default_manifests(csv_paths)
            runs = load_manifest(manifest_paths)
            runs = load_mrs_csv(csv_paths, runs)
            title = args.title

    points = bucket_runs(runs)
    if not points:
        print("No plottable runs found.", file=sys.stderr)
        return 2
    draw_plot(points, args.output, save_pdf=args.pdf, show=args.show, title=title)
    return 0


if __name__ == "__main__":
    sys.exit(main())
