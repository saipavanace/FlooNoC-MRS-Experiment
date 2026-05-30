#!/usr/bin/env bash
# Copyright 2026 ETH Zurich and University of Bologna.
# Licensed under the Apache License, Version 2.0, see LICENSE for details.
# SPDX-License-Identifier: Apache-2.0

set -euo pipefail

MESH=${MESH:-axi}
ROUTING=${ROUTING:-xy}
SIM=${SIM:-vcs}
TRAFFIC_TYPES=${TRAFFIC_TYPES:-"uniform shuffle hotspot hotspot_boundary"}
TRAFFIC_RWS=${TRAFFIC_RWS:-"read write"}
THROTTLE_SETTINGS=${THROTTLE_SETTINGS:-"0:0 5:0 10:0 20:0 40:0"}
THROTTLE_SEEDS=${THROTTLE_SEEDS:-"1 2 3"}
LOG_DIR=${LOG_DIR:-logs/mrs_sweep_${MESH}_${ROUTING}_${SIM}}
WORK=${WORK:-work_mrs_sweep_${MESH}_${ROUTING}_${SIM}}
MANIFEST=${MANIFEST:-${LOG_DIR}/manifest.csv}
BENDER=${BENDER:-bender}
VCS=${VCS:-vcs}
VLOGAN=${VLOGAN:-vlogan}
VSIM=${VSIM:-vsim}

if [[ -x ./bender && "${BENDER}" == "bender" ]]; then
  BENDER=./bender
fi

if [[ -n "${FLOOGEN_CMD:-}" ]]; then
  read -r -a FLOOGEN_ARGS <<< "${FLOOGEN_CMD}"
elif command -v uv >/dev/null 2>&1; then
  FLOOGEN_ARGS=(uv run floogen)
elif command -v floogen >/dev/null 2>&1; then
  FLOOGEN_ARGS=(floogen)
else
  echo "Could not find uv or floogen; set FLOOGEN_CMD to your floogen command" >&2
  exit 2
fi

case "${MESH}" in
  axi)
    TB_DUT=tb_floo_axi_mesh
    BENDER_TARGET=axi_mesh
    ;;
  nw)
    TB_DUT=tb_floo_nw_mesh
    BENDER_TARGET=nw_mesh
    ;;
  *)
    echo "Unsupported MESH=${MESH}; use axi or nw" >&2
    exit 2
    ;;
esac

make_arg_if_set() {
  local var_name=$1
  if [[ -n "${!var_name:-}" ]]; then
    printf "%s=%s\n" "${var_name}" "${!var_name}"
  fi
}

mapfile -t MRS_ARGS < <(
  make_arg_if_set MRS_READ_LATENCY_M
  make_arg_if_set MRS_READ_LATENCY_T
  make_arg_if_set MRS_WRITE_LATENCY_M
  make_arg_if_set MRS_WRITE_LATENCY_T
  make_arg_if_set MRS_CVAR_ALPHA_PCT
  make_arg_if_set MRS_ENABLE_MARGIN_CHECK
  make_arg_if_set TRAFFIC_INJ_RATIO
  make_arg_if_set FLOO_RTL_THROTTLE_DOMAIN
)

CONFIG=${CONFIG:-floogen/examples/${MESH}_mesh_${ROUTING}.yml}
mkdir -p "${LOG_DIR}"

"${FLOOGEN_ARGS[@]}" rtl -c "${CONFIG}" -o generated --no-format

case "${SIM}" in
  vcs)
    make compile-vcs \
      TB_DUT="${TB_DUT}" \
      EXTRA_BENDER_FLAGS="-t ${BENDER_TARGET}" \
      WORK="${WORK}" \
      BENDER="${BENDER}" \
      VCS="${VCS}" \
      VLOGAN="${VLOGAN}"
    ;;
  vsim)
    make compile-vsim \
      TB_DUT="${TB_DUT}" \
      EXTRA_BENDER_FLAGS="-t ${BENDER_TARGET}" \
      WORK="${WORK}" \
      BENDER="${BENDER}" \
      VSIM="${VSIM}"
    ;;
  *)
    echo "Unsupported SIM=${SIM}; use vcs or vsim" >&2
    exit 2
    ;;
esac

printf "source,mesh,routing,traffic,rw,throttle_enable,throttle_max_delay,throttle_fixed_delay,throttle_seed,exit_status,pass\n" \
  > "${MANIFEST}"

for setting in ${THROTTLE_SETTINGS}; do
  IFS=: read -r throttle_max_delay throttle_fixed_delay <<< "${setting}"
  throttle_fixed_delay=${throttle_fixed_delay:-0}
  throttle_enable=0
  if (( throttle_max_delay > 0 )) || (( throttle_fixed_delay > 0 )); then
    throttle_enable=1
  fi

  for throttle_seed in ${THROTTLE_SEEDS}; do
    for traffic in ${TRAFFIC_TYPES}; do
      for rw in ${TRAFFIC_RWS}; do
        make jobs TRAFFIC_TB=dma_mesh TRAFFIC_TYPE="${traffic}" TRAFFIC_RW="${rw}"

        log="${LOG_DIR}/${MESH}_${ROUTING}_${traffic}_${rw}_max${throttle_max_delay}_fix${throttle_fixed_delay}_seed${throttle_seed}.log"
        set +e
        case "${SIM}" in
          vcs)
            make run-vcs-batch \
              TB_DUT="${TB_DUT}" \
              WORK="${WORK}" \
              JOB_NAME=mesh \
              FLOO_RTL_THROTTLE_ENABLE="${throttle_enable}" \
              FLOO_RTL_THROTTLE_MAX_DELAY="${throttle_max_delay}" \
              FLOO_RTL_THROTTLE_FIXED_DELAY="${throttle_fixed_delay}" \
              FLOO_RTL_THROTTLE_SEED="${throttle_seed}" \
              "${MRS_ARGS[@]}" 2>&1 | tee "${log}"
            status=${PIPESTATUS[0]}
            ;;
          vsim)
            make run-vsim-batch \
              TB_DUT="${TB_DUT}" \
              WORK="${WORK}" \
              JOB_NAME=mesh \
              FLOO_RTL_THROTTLE_ENABLE="${throttle_enable}" \
              FLOO_RTL_THROTTLE_MAX_DELAY="${throttle_max_delay}" \
              FLOO_RTL_THROTTLE_FIXED_DELAY="${throttle_fixed_delay}" \
              FLOO_RTL_THROTTLE_SEED="${throttle_seed}" \
              "${MRS_ARGS[@]}" 2>&1 | tee "${log}"
            status=${PIPESTATUS[0]}
            ;;
        esac
        set -e

        pass=fail
        if (( status == 0 )); then
          pass=pass
        fi
        printf "%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s\n" \
          "${log}" "${MESH}" "${ROUTING}" "${traffic}" "${rw}" \
          "${throttle_enable}" "${throttle_max_delay}" "${throttle_fixed_delay}" \
          "${throttle_seed}" "${status}" "${pass}" \
          >> "${MANIFEST}"
      done
    done
  done
done

util/parse_mrs.py "${LOG_DIR}"/*.log \
  --csv "${LOG_DIR}/mrs_summary.csv" \
  --json "${LOG_DIR}/mrs_summary.json"

echo "Wrote ${MANIFEST}"
echo "Wrote ${LOG_DIR}/mrs_summary.csv"
