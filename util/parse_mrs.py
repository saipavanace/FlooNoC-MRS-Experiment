#!/usr/bin/env python3
# Copyright 2026 ETH Zurich and University of Bologna.
# Licensed under the Apache License, Version 2.0, see LICENSE for details.
# SPDX-License-Identifier: Apache-2.0

"""Parse FlooNoC MRS monitor lines into JSON or CSV."""

import argparse
import csv
import json
import re
from pathlib import Path


METRIC_RE = re.compile(r"^\[MRS (?P<name>.*?)\]\[(?P<metric>[^\]]+)\]\s+(?P<fields>.*)$")
SUMMARY_RE = re.compile(r"^\[MRS Summary (?P<name>.*?)\]\s+(?P<fields>.*)$")
KV_RE = re.compile(r"(?P<key>[A-Za-z_][A-Za-z0-9_]*)=(?P<value>\S+)")


def convert_value(value: str):
    """Convert a field value to int or float when possible."""
    try:
        if any(ch in value for ch in ".eE"):
            return float(value)
        return int(value, 0)
    except ValueError:
        return value


def parse_fields(field_text: str) -> dict:
    """Parse key=value fields from one log line."""
    fields = {}
    for match in KV_RE.finditer(field_text):
        fields[match.group("key")] = convert_value(match.group("value"))
    return fields


def monitor_record(records: dict, log_path: Path, name: str) -> dict:
    """Get or create a monitor record."""
    key = (str(log_path), name)
    if key not in records:
        records[key] = {"source": str(log_path), "monitor": name}
    return records[key]


def parse_log(log_path: Path, records: dict) -> None:
    """Parse MRS lines from a log file into records."""
    with log_path.open("r", encoding="utf-8", errors="replace") as log_file:
        for line in log_file:
            line = line.strip()
            metric_match = METRIC_RE.match(line)
            if metric_match:
                name = metric_match.group("name")
                metric = metric_match.group("metric")
                fields = parse_fields(metric_match.group("fields"))
                record = monitor_record(records, log_path, name)
                prefix = {
                    "ReadLatency": "read",
                    "WriteLatency": "write",
                    "OutstandingDepth": "outstanding",
                    "RobOccupancy": "rob_occupancy",
                    "Throttle": "throttle",
                    "RTLThrottle": "throttle",
                }.get(metric, metric.lower())
                if "fail" in fields and "over_t" not in fields:
                    fields["over_t"] = fields["fail"]
                for key, value in fields.items():
                    record[f"{prefix}_{key}"] = value
                continue

            summary_match = SUMMARY_RE.match(line)
            if summary_match:
                name = summary_match.group("name")
                record = monitor_record(records, log_path, name)
                record.update(parse_fields(summary_match.group("fields")))


def write_json(records: list, out_path: Path) -> None:
    """Write JSON output."""
    with out_path.open("w", encoding="utf-8") as out_file:
        json.dump(records, out_file, indent=2, sort_keys=True)
        out_file.write("\n")


def write_csv(records: list, out_path: Path) -> None:
    """Write CSV output with the union of all fields."""
    fieldnames = []
    for fixed in ("source", "monitor"):
        fieldnames.append(fixed)
    for record in records:
        for key in sorted(record):
            if key not in fieldnames:
                fieldnames.append(key)

    with out_path.open("w", encoding="utf-8", newline="") as out_file:
        writer = csv.DictWriter(out_file, fieldnames=fieldnames)
        writer.writeheader()
        writer.writerows(records)


def add_global_mrs(records: dict) -> None:
    """Add maximum monitor/log MRS values across all parsed boundaries."""
    global_by_source = {}
    for record in records.values():
        monitor_mrs = 0.0
        for key, value in record.items():
            if key in ("global_mrs",):
                continue
            if (key == "block_mrs" or key.endswith("_mrs")) and isinstance(value, (int, float)):
                monitor_mrs = max(monitor_mrs, float(value))
        record["block_mrs"] = max(float(record.get("block_mrs", 0.0)), monitor_mrs)
        source = record["source"]
        global_by_source[source] = max(global_by_source.get(source, 0.0), record["block_mrs"])

    for record in records.values():
        record["global_mrs"] = global_by_source.get(record["source"], 0.0)


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("logs", nargs="+", type=Path, help="Simulation logs to parse")
    parser.add_argument("--json", dest="json_path", type=Path, help="Write JSON summary")
    parser.add_argument("--csv", dest="csv_path", type=Path, help="Write CSV summary")
    args = parser.parse_args()

    records = {}
    for log_path in args.logs:
        parse_log(log_path, records)

    add_global_mrs(records)
    rows = sorted(records.values(), key=lambda row: (row["source"], row["monitor"]))
    if args.json_path:
        write_json(rows, args.json_path)
    if args.csv_path:
        write_csv(rows, args.csv_path)
    if not args.json_path and not args.csv_path:
        print(json.dumps(rows, indent=2, sort_keys=True))


if __name__ == "__main__":
    main()
