// Copyright 2023 ETH Zurich and University of Bologna.
// Solderpad Hardware License, Version 0.51, see LICENSE for details.
// SPDX-License-Identifier: SHL-0.51

// Authors:
//  - Tim Fischer <fischeti@iis.ee.ethz.ch>

/// A AXI4 Bus Monitor for measuring the throughput and latency of the AXI4 Bus
module axi_bw_monitor #(
  parameter type req_t     = logic,
  parameter type rsp_t    = logic,
  parameter int unsigned AxiIdWidth = 4,
  parameter int unsigned NumAxiIds = 2**AxiIdWidth,
  parameter string Name = "",
  parameter int unsigned ReadLatencyNearM = 150000,
  parameter int unsigned ReadLatencyFailT = 1930000,
  parameter int unsigned WriteLatencyNearM = 800,
  parameter int unsigned WriteLatencyFailT = 8000,
  parameter int unsigned OutstandingNearM = 88,
  parameter int unsigned OutstandingFailT = 132,
  parameter int unsigned CvarAlphaPct = 1,
  parameter bit EnableMarginCheck = 1'b0
) (
  input logic clk_i,
  input logic en_i,
  input logic end_of_sim_i,
  input req_t req_i,
  input rsp_t rsp_i,
  output logic [31:0] ar_in_flight_o,
  output logic [31:0] aw_in_flight_o
);

  int unsigned cycle_cnt;

  int unsigned ar_outstanding [NumAxiIds][$];
  int unsigned aw_outstanding [NumAxiIds][$];
  int unsigned read_latency [$];
  int unsigned write_latency [$];
  real read_latency_severity [$];
  real write_latency_severity [$];
  real read_latency_mean;
  real write_latency_mean;
  real read_latency_stddev;
  real write_latency_stddev;
  real read_latency_mrs;
  real write_latency_mrs;
  real outstanding_mrs;
  real read_latency_vmd;
  real write_latency_vmd;
  real outstanding_vmd;
  real block_mrs;
  real outstanding_severity [$];
  real read_bw;
  real write_bw;
  real read_util;
  real write_util;
  int unsigned ar_cnt;
  int unsigned aw_cnt;
  int unsigned w_cnt;
  int unsigned r_cnt;
  int unsigned read_latency_near_cnt;
  int unsigned write_latency_near_cnt;
  int unsigned read_latency_fail_cnt;
  int unsigned write_latency_fail_cnt;
  int unsigned outstanding_obs_cnt;
  int unsigned outstanding_near_cnt;
  int unsigned outstanding_fail_cnt;
  int unsigned read_latency_max;
  int unsigned write_latency_max;
  int unsigned outstanding_max;
  int unsigned read_latency_near_m;
  int unsigned read_latency_fail_t;
  int unsigned write_latency_near_m;
  int unsigned write_latency_fail_t;
  int unsigned outstanding_near_m;
  int unsigned outstanding_fail_t;
  int unsigned cvar_alpha_pct;
  bit enable_margin_check;

  int unsigned prev_r_last;

  function automatic bit margin_boundary_configured(
    input int unsigned near_m,
    input int unsigned fail_t
  );
    return fail_t > near_m;
  endfunction

  function automatic real latency_severity(
    input int unsigned latency,
    input int unsigned near_m,
    input int unsigned fail_t
  );
    if (!margin_boundary_configured(near_m, fail_t)) begin
      return 0.0;
    end else if (latency < near_m) begin
      return 0.0;
    end else if (latency > fail_t) begin
      return 1.0;
    end else begin
      return $itor(latency - near_m) / $itor(fail_t - near_m);
    end
  endfunction

  task automatic sample_outstanding_depth(input int unsigned depth);
    real severity;
    outstanding_obs_cnt++;
    if (depth > outstanding_max) begin
      outstanding_max = depth;
    end
    severity = latency_severity(depth, outstanding_near_m, outstanding_fail_t);
    if (severity > 0.0) begin
      outstanding_severity.push_back(severity);
      outstanding_vmd += severity;
      outstanding_near_cnt++;
    end
    if (margin_boundary_configured(outstanding_near_m, outstanding_fail_t) &&
        (depth > outstanding_fail_t)) begin
      outstanding_fail_cnt++;
      if (enable_margin_check) begin
        $error("[MRS %s][OutstandingDepth] observed depth %0d exceeded failure threshold %0d",
               Name, depth, outstanding_fail_t);
      end
    end
  endtask

  function automatic int unsigned cvar_tail_count(
    input int unsigned sample_count,
    input int unsigned alpha_pct
  );
    int unsigned pct;
    pct = (alpha_pct == 0) ? 1 : alpha_pct;
    if (pct > 100) begin
      pct = 100;
    end
    cvar_tail_count = (sample_count * pct + 99) / 100;
    if ((cvar_tail_count == 0) && (sample_count != 0)) begin
      cvar_tail_count = 1;
    end
  endfunction

  function automatic real cvar_alpha(
    input real samples[$],
    input int unsigned sample_count,
    input int unsigned alpha_pct
  );
    real sorted[$];
    real sum;
    int unsigned sample_limit;
    int unsigned tail_count;

    if ((sample_count == 0) || (samples.size() == 0)) begin
      return 0.0;
    end

    sorted = samples;
    sorted.rsort();
    tail_count = cvar_tail_count(sample_count, alpha_pct);
    sample_limit = (sorted.size() < tail_count) ? sorted.size() : tail_count;
    sum = 0.0;
    for (int i = 0; i < sample_limit; i++) begin
      sum += sorted[i];
    end
    return sum / $itor(tail_count);
  endfunction


  initial begin
    cycle_cnt = 0;
    @(posedge en_i);
    while(!end_of_sim_i) begin
      @(posedge clk_i);
      cycle_cnt++;
    end
  end

  always @(posedge clk_i) begin
    ar_in_flight_o = 0;
    aw_in_flight_o = 0;
    for (int i = 0; i < NumAxiIds; i++) begin
      ar_in_flight_o += ar_outstanding[i].size();
      aw_in_flight_o += aw_outstanding[i].size();
    end
  end

  initial begin
    int unsigned enable_margin_check_plusarg;
    read_latency_near_m = ReadLatencyNearM;
    read_latency_fail_t = ReadLatencyFailT;
    write_latency_near_m = WriteLatencyNearM;
    write_latency_fail_t = WriteLatencyFailT;
    outstanding_near_m = OutstandingNearM;
    outstanding_fail_t = OutstandingFailT;
    cvar_alpha_pct = CvarAlphaPct;
    enable_margin_check = EnableMarginCheck;
    void'($value$plusargs("MRS_READ_LATENCY_M=%d", read_latency_near_m));
    void'($value$plusargs("MRS_READ_LATENCY_T=%d", read_latency_fail_t));
    void'($value$plusargs("MRS_WRITE_LATENCY_M=%d", write_latency_near_m));
    void'($value$plusargs("MRS_WRITE_LATENCY_T=%d", write_latency_fail_t));
    void'($value$plusargs("MRS_OUTSTANDING_M=%d", outstanding_near_m));
    void'($value$plusargs("MRS_OUTSTANDING_T=%d", outstanding_fail_t));
    void'($value$plusargs("MRS_CVAR_ALPHA_PCT=%d", cvar_alpha_pct));
    if ($test$plusargs("MRS_ENABLE_MARGIN_CHECK")) begin
      enable_margin_check = 1'b1;
    end
    if ($value$plusargs("MRS_ENABLE_MARGIN_CHECK=%d", enable_margin_check_plusarg)) begin
      enable_margin_check = (enable_margin_check_plusarg != 0);
    end

    ar_cnt = 0;
    aw_cnt = 0;
    w_cnt = 0;
    r_cnt = 0;
    read_latency_mean = 0;
    write_latency_mean = 0;
    read_latency_stddev = 0;
    write_latency_stddev = 0;
    read_latency_mrs = 0;
    write_latency_mrs = 0;
    outstanding_mrs = 0;
    read_latency_vmd = 0;
    write_latency_vmd = 0;
    outstanding_vmd = 0;
    block_mrs = 0;
    read_bw = 0;
    write_bw = 0;
    read_util = 0;
    write_util = 0;
    read_latency_near_cnt = 0;
    write_latency_near_cnt = 0;
    read_latency_fail_cnt = 0;
    write_latency_fail_cnt = 0;
    outstanding_obs_cnt = 0;
    outstanding_near_cnt = 0;
    outstanding_fail_cnt = 0;
    read_latency_max = 0;
    write_latency_max = 0;
    outstanding_max = 0;
    prev_r_last = 1;
    @(posedge en_i);
    while(!end_of_sim_i) begin
      @(posedge clk_i);
      if (req_i.ar_valid && rsp_i.ar_ready) begin
        ar_outstanding[req_i.ar.id].push_back(cycle_cnt);
        ar_cnt++;
      end
      if (req_i.aw_valid && rsp_i.aw_ready) begin
        aw_outstanding[req_i.aw.id].push_back(cycle_cnt);
        aw_cnt++;
      end
      if (req_i.w_valid && rsp_i.w_ready) begin
        w_cnt++;
      end
      if (rsp_i.r_valid && req_i.r_ready) begin
        r_cnt++;
        if (prev_r_last) begin
          int unsigned latency;
          real severity;
          latency = cycle_cnt - ar_outstanding[rsp_i.r.id].pop_front();
          read_latency.push_back(latency);
          if (latency > read_latency_max) begin
            read_latency_max = latency;
          end
          severity = latency_severity(latency, read_latency_near_m, read_latency_fail_t);
          if (severity > 0.0) begin
            read_latency_severity.push_back(severity);
            read_latency_vmd += severity;
            read_latency_near_cnt++;
          end
          if (margin_boundary_configured(read_latency_near_m, read_latency_fail_t) &&
              (latency > read_latency_fail_t)) begin
            read_latency_fail_cnt++;
            if (enable_margin_check) begin
              $error("[MRS %s][ReadLatency] observed latency %0d exceeded failure threshold %0d",
                     Name, latency, read_latency_fail_t);
            end
          end
        end
        prev_r_last = rsp_i.r.last;
      end
      if (rsp_i.b_valid && req_i.b_ready) begin
        int unsigned latency;
        real severity;
        latency = cycle_cnt - aw_outstanding[rsp_i.b.id].pop_front();
        write_latency.push_back(latency);
        if (latency > write_latency_max) begin
          write_latency_max = latency;
        end
        severity = latency_severity(latency, write_latency_near_m, write_latency_fail_t);
        if (severity > 0.0) begin
          write_latency_severity.push_back(severity);
          write_latency_vmd += severity;
          write_latency_near_cnt++;
        end
        if (margin_boundary_configured(write_latency_near_m, write_latency_fail_t) &&
            (latency > write_latency_fail_t)) begin
          write_latency_fail_cnt++;
          if (enable_margin_check) begin
            $error("[MRS %s][WriteLatency] observed latency %0d exceeded failure threshold %0d",
                   Name, latency, write_latency_fail_t);
          end
        end
      end
      sample_outstanding_depth(ar_in_flight_o + aw_in_flight_o);
    end

    // Calculate the average of all latencies
    foreach (read_latency[i]) begin
      read_latency_mean += read_latency[i];
    end
    foreach (write_latency[i]) begin
      write_latency_mean += write_latency[i];
    end
    if (read_latency.size() == 0) begin
      read_latency_mean = 0;
    end else begin
      read_latency_mean = read_latency_mean / read_latency.size();
    end
    if (write_latency.size() == 0) begin
      write_latency_mean = 0;
    end else begin
      write_latency_mean = write_latency_mean / write_latency.size();
    end
    // Calculate the standard deviation of all latencies
    foreach (read_latency[i]) begin
      read_latency_stddev += (read_latency[i] - read_latency_mean) ** 2;
    end
    foreach (write_latency[i]) begin
      write_latency_stddev += (write_latency[i] - write_latency_mean) ** 2;
    end
    if (read_latency.size() == 0) begin
      read_latency_stddev = 0;
    end else begin
      read_latency_stddev = $sqrt(read_latency_stddev / read_latency.size());
    end
    if (write_latency.size() == 0) begin
      write_latency_stddev = 0;
    end else begin
      write_latency_stddev = $sqrt(write_latency_stddev / write_latency.size());
    end

    // Calculate the BW and utilization
    read_bw = real'(r_cnt) * $bits(rsp_i.r.data) / real'(cycle_cnt);
    write_bw = real'(w_cnt) * $bits(req_i.w.data) / real'(cycle_cnt);
    read_util = real'(r_cnt) * 100 / real'(cycle_cnt);
    write_util = real'(w_cnt) * 100 / real'(cycle_cnt);

    read_latency_mrs = cvar_alpha(read_latency_severity, read_latency.size(),
                                  cvar_alpha_pct);
    write_latency_mrs = cvar_alpha(write_latency_severity, write_latency.size(),
                                   cvar_alpha_pct);
    outstanding_mrs = cvar_alpha(outstanding_severity, outstanding_obs_cnt,
                                 cvar_alpha_pct);
    block_mrs = (read_latency_mrs > write_latency_mrs) ? read_latency_mrs : write_latency_mrs;
    block_mrs = (outstanding_mrs > block_mrs) ? outstanding_mrs : block_mrs;

    $display("[Monitor %s][Read] Latency: %0.2f +- %0.2f, BW: %0.2f Bits/cycle, Util: %0.2f%%",
             Name, read_latency_mean, read_latency_stddev, read_bw, read_util);
    $display("[Monitor %s][Write] Latency: %0.2f +- %0.2f, BW: %0.2f Bits/cycle, Util: %0.2f%%",
             Name, write_latency_mean, write_latency_stddev, write_bw, write_util);
    $display("[MRS %s][ReadLatency] obs=%0d near=%0d over_t=%0d max=%0d M=%0d T=%0d cvar_alpha=%0.2f mrs=%0.4f vmd=%0.4f",
             Name, read_latency.size(), read_latency_near_cnt, read_latency_fail_cnt,
             read_latency_max, read_latency_near_m, read_latency_fail_t,
             $itor(cvar_alpha_pct) / 100.0,
             read_latency_mrs, read_latency_vmd);
    $display("[MRS %s][WriteLatency] obs=%0d near=%0d over_t=%0d max=%0d M=%0d T=%0d cvar_alpha=%0.2f mrs=%0.4f vmd=%0.4f",
             Name, write_latency.size(), write_latency_near_cnt, write_latency_fail_cnt,
             write_latency_max, write_latency_near_m, write_latency_fail_t,
             $itor(cvar_alpha_pct) / 100.0,
             write_latency_mrs, write_latency_vmd);
    $display("[MRS %s][OutstandingDepth] obs=%0d near=%0d over_t=%0d max=%0d M=%0d T=%0d cvar_alpha=%0.2f mrs=%0.4f vmd=%0.4f",
             Name, outstanding_obs_cnt, outstanding_near_cnt, outstanding_fail_cnt,
             outstanding_max, outstanding_near_m, outstanding_fail_t,
             $itor(cvar_alpha_pct) / 100.0,
             outstanding_mrs, outstanding_vmd);
    $display("[MRS Summary %s] block_mrs=%0.4f", Name, block_mrs);
  end

endmodule
