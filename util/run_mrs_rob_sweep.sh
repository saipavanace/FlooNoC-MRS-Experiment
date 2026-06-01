#!/usr/bin/env bash
# Copyright 2026 ETH Zurich and University of Bologna.
# Licensed under the Apache License, Version 2.0, see LICENSE for details.
# SPDX-License-Identifier: Apache-2.0

set -euo pipefail

TB_DUT=${TB_DUT:-tb_floo_rob}
SIM=${SIM:-vcs}
LOG_DIR=${LOG_DIR:-logs/mrs_rob_15_vcs}
MANIFEST=${MANIFEST:-${LOG_DIR}/manifest.csv}
MRS_CSV=${MRS_CSV:-${LOG_DIR}/mrs_summary.csv}
MRS_JSON=${MRS_JSON:-${LOG_DIR}/mrs_summary.json}
PAPER_CSV=${PAPER_CSV:-${LOG_DIR}/paper_data.csv}
THROTTLE_MAX_DELAYS=${THROTTLE_MAX_DELAYS:-"0 1 2 3 4 5 6 7 8 9 10 11 12 13 14"}
THROTTLE_FIXED_DELAY=${THROTTLE_FIXED_DELAY:-0}
# Each entry is max_delay:fixed_delay. A nonzero fixed_delay gives a controlled sweep;
# a nonzero max_delay with fixed_delay 0 gives a random 1..max_delay throttle.
THROTTLE_SETTINGS=${THROTTLE_SETTINGS:-"0:0 0:8 0:16 0:24 0:32 0:40 0:48 0:56 0:64 0:72 0:80 0:88 0:96 0:104 0:112"}
THROTTLE_SEED=${THROTTLE_SEED:-1}
THROTTLE_DOMAIN=${THROTTLE_DOMAIN:-2}
COMPILE=${COMPILE:-0}

BENDER=${BENDER:-bender}
VCS=${VCS:-vcs}
VLOGAN=${VLOGAN:-vlogan}
VCS_PARAMS=${VCS_PARAMS:--full64}

MRS_READ_LATENCY_M=${MRS_READ_LATENCY_M:-150000}
MRS_READ_LATENCY_T=${MRS_READ_LATENCY_T:-1930000}
MRS_WRITE_LATENCY_M=${MRS_WRITE_LATENCY_M:-800}
MRS_WRITE_LATENCY_T=${MRS_WRITE_LATENCY_T:-8000}
MRS_OUTSTANDING_M=${MRS_OUTSTANDING_M:-88}
MRS_OUTSTANDING_T=${MRS_OUTSTANDING_T:-132}
MRS_ROB_OCCUPANCY_M=${MRS_ROB_OCCUPANCY_M:-14}
MRS_ROB_OCCUPANCY_T=${MRS_ROB_OCCUPANCY_T:-42}
MRS_CVAR_ALPHA_PCT=${MRS_CVAR_ALPHA_PCT:-1}
MRS_ENABLE_MARGIN_CHECK=${MRS_ENABLE_MARGIN_CHECK:-0}

if [[ -x ./bender && "${BENDER}" == "bender" ]]; then
  BENDER=./bender
fi

mkdir -p "${LOG_DIR}"

if (( COMPILE != 0 )); then
  make compile-vcs \
    TB_DUT="${TB_DUT}" \
    BENDER="${BENDER}" \
    VCS="${VCS}" \
    VLOGAN="${VLOGAN}" \
    VCS_PARAMS="${VCS_PARAMS}"
fi

printf "run_id,source,test,throttle_enable,throttle_max_delay,throttle_fixed_delay,throttle_seed,throttle_domain,exit_status,pass\n" \
  > "${MANIFEST}"

RUN_LOGS=()
run_id=0
if [[ -z "${THROTTLE_SETTINGS}" ]]; then
  for throttle_max_delay in ${THROTTLE_MAX_DELAYS}; do
    THROTTLE_SETTINGS+="${throttle_max_delay}:${THROTTLE_FIXED_DELAY} "
  done
fi

for setting in ${THROTTLE_SETTINGS}; do
  IFS=: read -r throttle_max_delay throttle_fixed_delay <<< "${setting}"
  throttle_fixed_delay=${throttle_fixed_delay:-0}
  run_id=$((run_id + 1))
  throttle_enable=0
  if (( throttle_max_delay > 0 )) || (( throttle_fixed_delay > 0 )); then
    throttle_enable=1
  fi

  log="${LOG_DIR}/run_$(printf "%02d" "${run_id}")_max${throttle_max_delay}_fix${throttle_fixed_delay}_seed${THROTTLE_SEED}.log"
  RUN_LOGS+=("${log}")
  set +e
  make run-vcs-batch \
    TB_DUT="${TB_DUT}" \
    FLOO_RTL_THROTTLE_ENABLE="${throttle_enable}" \
    FLOO_RTL_THROTTLE_MAX_DELAY="${throttle_max_delay}" \
    FLOO_RTL_THROTTLE_FIXED_DELAY="${throttle_fixed_delay}" \
    FLOO_RTL_THROTTLE_SEED="${THROTTLE_SEED}" \
    FLOO_RTL_THROTTLE_DOMAIN="${THROTTLE_DOMAIN}" \
    MRS_READ_LATENCY_M="${MRS_READ_LATENCY_M}" \
    MRS_READ_LATENCY_T="${MRS_READ_LATENCY_T}" \
    MRS_WRITE_LATENCY_M="${MRS_WRITE_LATENCY_M}" \
    MRS_WRITE_LATENCY_T="${MRS_WRITE_LATENCY_T}" \
    MRS_OUTSTANDING_M="${MRS_OUTSTANDING_M}" \
    MRS_OUTSTANDING_T="${MRS_OUTSTANDING_T}" \
    MRS_ROB_OCCUPANCY_M="${MRS_ROB_OCCUPANCY_M}" \
    MRS_ROB_OCCUPANCY_T="${MRS_ROB_OCCUPANCY_T}" \
    MRS_CVAR_ALPHA_PCT="${MRS_CVAR_ALPHA_PCT}" \
    MRS_ENABLE_MARGIN_CHECK="${MRS_ENABLE_MARGIN_CHECK}" \
    > "${log}" 2>&1
  status=$?
  set -e

  pass=fail
  if (( status == 0 )); then
    pass=pass
  fi
  printf "%s,%s,%s,%s,%s,%s,%s,%s,%s,%s\n" \
    "${run_id}" "${log}" "${TB_DUT}" "${throttle_enable}" "${throttle_max_delay}" \
    "${throttle_fixed_delay}" "${THROTTLE_SEED}" "${THROTTLE_DOMAIN}" "${status}" "${pass}" \
    >> "${MANIFEST}"

  printf "run %02d max_delay=%s fixed_delay=%s status=%s\n" \
    "${run_id}" "${throttle_max_delay}" "${throttle_fixed_delay}" "${status}"
  rg "\\[MRS rob_router\\]|\\[MRS Summary|\\[MRS .*\\]\\[RTLThrottle\\]" "${log}" || true
done

util/parse_mrs.py "${RUN_LOGS[@]}" --csv "${MRS_CSV}" --json "${MRS_JSON}"
util/summarize_mrs_runs.py --manifest "${MANIFEST}" --mrs-csv "${MRS_CSV}" --out "${PAPER_CSV}"

echo "Wrote ${MANIFEST}"
echo "Wrote ${MRS_CSV}"
echo "Wrote ${MRS_JSON}"
echo "Wrote ${PAPER_CSV}"
