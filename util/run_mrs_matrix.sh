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
LOG_DIR=${LOG_DIR:-logs/mrs_${MESH}_${ROUTING}_${SIM}}
WORK=${WORK:-work_${MESH}_mesh_${ROUTING}_${SIM}}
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

for traffic in ${TRAFFIC_TYPES}; do
  for rw in ${TRAFFIC_RWS}; do
    make jobs TRAFFIC_TB=dma_mesh TRAFFIC_TYPE="${traffic}" TRAFFIC_RW="${rw}"
    log="${LOG_DIR}/${MESH}_${ROUTING}_${traffic}_${rw}.log"
    case "${SIM}" in
      vcs)
        make run-vcs-batch TB_DUT="${TB_DUT}" WORK="${WORK}" JOB_NAME=mesh | tee "${log}"
        ;;
      vsim)
        make run-vsim-batch TB_DUT="${TB_DUT}" WORK="${WORK}" JOB_NAME=mesh | tee "${log}"
        ;;
    esac
  done
done

util/parse_mrs.py "${LOG_DIR}"/*.log \
  --csv "${LOG_DIR}/mrs_summary.csv" \
  --json "${LOG_DIR}/mrs_summary.json"
