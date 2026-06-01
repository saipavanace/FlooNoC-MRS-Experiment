#!/usr/bin/env python3
# Copyright 2026 ETH Zurich and University of Bologna.
# Licensed under the Apache License, Version 2.0, see LICENSE for details.
# SPDX-License-Identifier: Apache-2.0

"""Build one paper-friendly CSV row per MRS sweep run."""

import argparse
import csv
from collections import defaultdict
from pathlib import Path


OUTPUT_FIELDS = [
    "run_id",
    "test",
    "pass_rate",
    "timeout_assertion_failures",
    "observed_transaction_count",
    "read_observations",
    "write_observations",
    "outstanding_observations",
    "rob_occupancy_observations",
    "maximum_read_request_age_cycles",
    "maximum_write_request_age_cycles",
    "maximum_request_age_cycles",
    "maximum_outstanding_depth",
    "maximum_rob_occupancy",
    "near_miss_events",
    "latency_near_miss_events",
    "outstanding_near_miss_events",
    "rob_occupancy_near_miss_events",
    "latency_over_t_count",
    "outstanding_over_t_count",
    "rob_occupancy_over_t_count",
    "timeout_boundary_mrs",
    "read_latency_mrs",
    "write_latency_mrs",
    "outstanding_depth_mrs",
    "rob_occupancy_mrs",
    "block_level_mrs",
    "rtl_throttle_enable",
    "rtl_throttle_max_delay",
    "rtl_throttle_fixed_delay",
    "rtl_throttle_seed",
    "rtl_throttle_domain",
    "rtl_throttle_events",
    "rtl_added_delay_cycles",
    "rtl_throttle_handshakes",
    "dashboard_interpretation",
    "log",
]


def to_int(value, default=0):
    if value in (None, ""):
        return default
    try:
        return int(float(value))
    except ValueError:
        return default


def to_float(value, default=0.0):
    if value in (None, ""):
        return default
    try:
        return float(value)
    except ValueError:
        return default


def interpretation(pass_rate, block_mrs):
    if pass_rate < 100.0:
        return "Fail"
    if block_mrs < 0.10:
        return "Healthy"
    if block_mrs < 0.30:
        return "Monitor"
    if block_mrs < 0.80:
        return "Investigate"
    return "Block sign-off"


def read_csv(path):
    with path.open("r", encoding="utf-8", newline="") as csv_file:
        return list(csv.DictReader(csv_file))


def collect_mrs_by_source(mrs_rows):
    by_source = defaultdict(lambda: {
        "read_observations": 0,
        "write_observations": 0,
        "outstanding_observations": 0,
        "rob_occupancy_observations": 0,
        "maximum_read_request_age_cycles": 0,
        "maximum_write_request_age_cycles": 0,
        "maximum_request_age_cycles": 0,
        "maximum_outstanding_depth": 0,
        "maximum_rob_occupancy": 0,
        "near_miss_events": 0,
        "latency_near_miss_events": 0,
        "outstanding_near_miss_events": 0,
        "rob_occupancy_near_miss_events": 0,
        "latency_over_t_count": 0,
        "outstanding_over_t_count": 0,
        "rob_occupancy_over_t_count": 0,
        "timeout_boundary_mrs": 0.0,
        "read_latency_mrs": 0.0,
        "write_latency_mrs": 0.0,
        "outstanding_depth_mrs": 0.0,
        "rob_occupancy_mrs": 0.0,
        "block_level_mrs": 0.0,
        "rtl_throttle_events": 0,
        "rtl_added_delay_cycles": 0,
        "rtl_throttle_handshakes": 0,
    })

    for row in mrs_rows:
        source = row.get("source", "")
        if not source:
            continue
        out = by_source[source]

        if row.get("read_obs", "") != "" or row.get("write_obs", "") != "":
            read_obs = to_int(row.get("read_obs"))
            write_obs = to_int(row.get("write_obs"))
            read_near = to_int(row.get("read_near"))
            write_near = to_int(row.get("write_near"))
            read_over_t = to_int(row.get("read_over_t"))
            write_over_t = to_int(row.get("write_over_t"))
            read_max = to_int(row.get("read_max"))
            write_max = to_int(row.get("write_max"))
            read_mrs = to_float(row.get("read_mrs"))
            write_mrs = to_float(row.get("write_mrs"))

            out["read_observations"] += read_obs
            out["write_observations"] += write_obs
            out["latency_near_miss_events"] += read_near + write_near
            out["latency_over_t_count"] += read_over_t + write_over_t
            out["maximum_read_request_age_cycles"] = max(
                out["maximum_read_request_age_cycles"], read_max
            )
            out["maximum_write_request_age_cycles"] = max(
                out["maximum_write_request_age_cycles"], write_max
            )
            out["maximum_request_age_cycles"] = max(
                out["maximum_request_age_cycles"], read_max, write_max
            )
            out["timeout_boundary_mrs"] = max(
                out["timeout_boundary_mrs"], read_mrs, write_mrs
            )
            out["read_latency_mrs"] = max(out["read_latency_mrs"], read_mrs)
            out["write_latency_mrs"] = max(out["write_latency_mrs"], write_mrs)
            out["block_level_mrs"] = max(
                out["block_level_mrs"], to_float(row.get("block_mrs"))
            )

        if row.get("outstanding_obs", "") != "":
            out["outstanding_observations"] += to_int(row.get("outstanding_obs"))
            out["outstanding_near_miss_events"] += to_int(row.get("outstanding_near"))
            out["outstanding_over_t_count"] += to_int(row.get("outstanding_over_t"))
            out["maximum_outstanding_depth"] = max(
                out["maximum_outstanding_depth"], to_int(row.get("outstanding_max"))
            )
            out["outstanding_depth_mrs"] = max(
                out["outstanding_depth_mrs"], to_float(row.get("outstanding_mrs"))
            )
            out["block_level_mrs"] = max(
                out["block_level_mrs"], to_float(row.get("outstanding_mrs"))
            )

        if row.get("rob_occupancy_obs", "") != "":
            out["rob_occupancy_observations"] += to_int(row.get("rob_occupancy_obs"))
            out["rob_occupancy_near_miss_events"] += to_int(row.get("rob_occupancy_near"))
            out["rob_occupancy_over_t_count"] += to_int(row.get("rob_occupancy_over_t"))
            out["maximum_rob_occupancy"] = max(
                out["maximum_rob_occupancy"], to_int(row.get("rob_occupancy_max"))
            )
            out["rob_occupancy_mrs"] = max(
                out["rob_occupancy_mrs"], to_float(row.get("rob_occupancy_mrs"))
            )
            out["block_level_mrs"] = max(
                out["block_level_mrs"], to_float(row.get("rob_occupancy_mrs"))
            )

        out["near_miss_events"] = (
            out["latency_near_miss_events"]
            + out["outstanding_near_miss_events"]
            + out["rob_occupancy_near_miss_events"]
        )

        if row.get("throttle_events", "") != "":
            out["rtl_throttle_events"] += to_int(row.get("throttle_events"))
            out["rtl_added_delay_cycles"] += to_int(row.get("throttle_added_delay_cycles"))
            out["rtl_throttle_handshakes"] += to_int(row.get("throttle_handshakes"))

    return by_source


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--manifest", required=True, type=Path)
    parser.add_argument("--mrs-csv", required=True, type=Path)
    parser.add_argument("--out", required=True, type=Path)
    args = parser.parse_args()

    manifest_rows = read_csv(args.manifest)
    mrs_by_source = collect_mrs_by_source(read_csv(args.mrs_csv))

    rows = []
    for manifest in manifest_rows:
        source = manifest["source"]
        mrs = mrs_by_source[source]
        pass_rate = 100.0 if manifest.get("pass") == "pass" else 0.0
        observed = mrs["read_observations"] + mrs["write_observations"]
        block_mrs = mrs["block_level_mrs"]
        over_t = (
            mrs["latency_over_t_count"]
            + mrs["outstanding_over_t_count"]
            + mrs["rob_occupancy_over_t_count"]
        )

        rows.append({
            "run_id": manifest.get("run_id", ""),
            "test": manifest.get("test", ""),
            "pass_rate": f"{pass_rate:.1f}",
            "timeout_assertion_failures": over_t,
            "observed_transaction_count": observed,
            "read_observations": mrs["read_observations"],
            "write_observations": mrs["write_observations"],
            "outstanding_observations": mrs["outstanding_observations"],
            "rob_occupancy_observations": mrs["rob_occupancy_observations"],
            "maximum_read_request_age_cycles": mrs["maximum_read_request_age_cycles"],
            "maximum_write_request_age_cycles": mrs["maximum_write_request_age_cycles"],
            "maximum_request_age_cycles": mrs["maximum_request_age_cycles"],
            "maximum_outstanding_depth": mrs["maximum_outstanding_depth"],
            "maximum_rob_occupancy": mrs["maximum_rob_occupancy"],
            "near_miss_events": mrs["near_miss_events"],
            "latency_near_miss_events": mrs["latency_near_miss_events"],
            "outstanding_near_miss_events": mrs["outstanding_near_miss_events"],
            "rob_occupancy_near_miss_events": mrs["rob_occupancy_near_miss_events"],
            "latency_over_t_count": over_t,
            "outstanding_over_t_count": mrs["outstanding_over_t_count"],
            "rob_occupancy_over_t_count": mrs["rob_occupancy_over_t_count"],
            "timeout_boundary_mrs": f"{mrs['timeout_boundary_mrs']:.4f}",
            "read_latency_mrs": f"{mrs['read_latency_mrs']:.4f}",
            "write_latency_mrs": f"{mrs['write_latency_mrs']:.4f}",
            "outstanding_depth_mrs": f"{mrs['outstanding_depth_mrs']:.4f}",
            "rob_occupancy_mrs": f"{mrs['rob_occupancy_mrs']:.4f}",
            "block_level_mrs": f"{block_mrs:.4f}",
            "rtl_throttle_enable": manifest.get("throttle_enable", ""),
            "rtl_throttle_max_delay": manifest.get("throttle_max_delay", ""),
            "rtl_throttle_fixed_delay": manifest.get("throttle_fixed_delay", ""),
            "rtl_throttle_seed": manifest.get("throttle_seed", ""),
            "rtl_throttle_domain": manifest.get("throttle_domain", ""),
            "rtl_throttle_events": mrs["rtl_throttle_events"],
            "rtl_added_delay_cycles": mrs["rtl_added_delay_cycles"],
            "rtl_throttle_handshakes": mrs["rtl_throttle_handshakes"],
            "dashboard_interpretation": interpretation(pass_rate, block_mrs),
            "log": source,
        })

    args.out.parent.mkdir(parents=True, exist_ok=True)
    with args.out.open("w", encoding="utf-8", newline="") as out_file:
        writer = csv.DictWriter(out_file, fieldnames=OUTPUT_FIELDS)
        writer.writeheader()
        writer.writerows(rows)


if __name__ == "__main__":
    main()
