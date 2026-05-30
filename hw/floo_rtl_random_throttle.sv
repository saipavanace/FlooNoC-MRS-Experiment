// Copyright 2026 ETH Zurich and University of Bologna.
// Solderpad Hardware License, Version 0.51, see LICENSE for details.
// SPDX-License-Identifier: SHL-0.51

/// Simulation-controlled RTL throttle for injecting NoC-internal ready/valid stalls.
///
/// This module is disabled by default. It is intentionally instantiated in real
/// RTL paths, so enabling it models a timing/control regression inside the DUT
/// rather than external DV traffic backpressure.
module floo_rtl_random_throttle #(
  parameter int unsigned NumVirtChannels = 1,
  parameter int unsigned NumPhysChannels = 1,
  parameter int unsigned InstanceId = 0,
  parameter int unsigned Domain = 0,
  parameter type flit_t = logic
) (
  input  logic clk_i,
  input  logic rst_ni,

  input  logic [NumVirtChannels-1:0] valid_i,
  output logic [NumVirtChannels-1:0] ready_o,
  input  flit_t [NumPhysChannels-1:0] data_i,

  output logic [NumVirtChannels-1:0] valid_o,
  input  logic [NumVirtChannels-1:0] ready_i,
  output flit_t [NumPhysChannels-1:0] data_o
);

  typedef enum logic [1:0] {
    Idle,
    Stall,
    Pass
  } state_e;

  state_e state_q, state_d;
  logic [31:0] rng_q;
  int unsigned delay_cnt_q, delay_cnt_d;
  int unsigned selected_delay;
  bit enable_throttle;
  bit domain_match;
  int unsigned max_delay;
  int unsigned fixed_delay;
  int unsigned seed;
  int unsigned selected_domain;
  logic throttle_now;
  logic handshake;
  longint unsigned delay_cycles_q, delay_events_q, handshakes_q;

  assign data_o = data_i;
  assign handshake = |(valid_o & ready_i);

  function automatic logic [31:0] xorshift32(input logic [31:0] value);
    logic [31:0] x;
    begin
      x = (value == 32'h0) ? 32'h1 : value;
      x = x ^ (x << 13);
      x = x ^ (x >> 17);
      x = x ^ (x << 5);
      return x;
    end
  endfunction

  function automatic int unsigned pick_delay(
    input logic [31:0] random_value,
    input int unsigned configured_max_delay,
    input int unsigned configured_fixed_delay
  );
    if (configured_fixed_delay != 0) begin
      return configured_fixed_delay;
    end else if (configured_max_delay == 0) begin
      return 0;
    end else begin
      return (random_value % configured_max_delay) + 1;
    end
  endfunction

`ifndef SYNTHESIS
  initial begin
    int unsigned enable_plusarg;
    enable_throttle = 1'b0;
    domain_match = 1'b1;
    max_delay = 5;
    fixed_delay = 0;
    seed = 1;
    selected_domain = 0;

    if ($test$plusargs("FLOO_RTL_THROTTLE")) begin
      enable_throttle = 1'b1;
    end
    if ($value$plusargs("FLOO_RTL_THROTTLE_ENABLE=%d", enable_plusarg)) begin
      enable_throttle = (enable_plusarg != 0);
    end
    void'($value$plusargs("FLOO_RTL_THROTTLE_MAX_DELAY=%d", max_delay));
    void'($value$plusargs("FLOO_RTL_THROTTLE_FIXED_DELAY=%d", fixed_delay));
    void'($value$plusargs("FLOO_RTL_THROTTLE_SEED=%d", seed));
    void'($value$plusargs("FLOO_RTL_THROTTLE_DOMAIN=%d", selected_domain));
    domain_match = (selected_domain == 0) || (selected_domain == Domain);
    seed = seed + 32'd17 * InstanceId;
  end
`else
  always_comb begin
    enable_throttle = 1'b0;
    domain_match = 1'b0;
    max_delay = 0;
    fixed_delay = 0;
    seed = 1 + 32'd17 * InstanceId;
    selected_domain = 0;
  end
`endif

  always_comb begin
    selected_delay = pick_delay(rng_q, max_delay, fixed_delay);
    throttle_now = enable_throttle && domain_match && (|valid_i) && (selected_delay != 0);

    state_d = state_q;
    delay_cnt_d = delay_cnt_q;
    valid_o = '0;
    ready_o = ready_i;

    unique case (state_q)
      Idle: begin
        if (throttle_now) begin
          ready_o = '0;
          if (selected_delay > 1) begin
            state_d = Stall;
            delay_cnt_d = selected_delay - 1;
          end else begin
            state_d = Pass;
            delay_cnt_d = 0;
          end
        end else begin
          valid_o = valid_i;
          ready_o = ready_i;
          if ((|valid_i) && !handshake) begin
            state_d = Pass;
          end
        end
      end
      Stall: begin
        valid_o = '0;
        ready_o = '0;
        if (delay_cnt_q <= 1) begin
          state_d = Pass;
          delay_cnt_d = 0;
        end else begin
          delay_cnt_d = delay_cnt_q - 1;
        end
      end
      Pass: begin
        valid_o = valid_i;
        ready_o = ready_i;
        if (!(|valid_i) || handshake) begin
          state_d = Idle;
        end
      end
      default: begin
        state_d = Idle;
        delay_cnt_d = 0;
      end
    endcase
  end

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      state_q <= Idle;
      rng_q <= (seed == 0) ? 32'h1 : seed;
      delay_cnt_q <= 0;
      delay_cycles_q <= 0;
      delay_events_q <= 0;
      handshakes_q <= 0;
    end else begin
      state_q <= state_d;
      rng_q <= xorshift32(rng_q);
      delay_cnt_q <= delay_cnt_d;
      if ((state_q == Idle) && throttle_now) begin
        delay_events_q <= delay_events_q + 1;
        delay_cycles_q <= delay_cycles_q + selected_delay;
      end
      if (handshake) begin
        handshakes_q <= handshakes_q + 1;
      end
    end
  end

`ifndef SYNTHESIS
  final begin
    if (enable_throttle || (delay_events_q != 0)) begin
      $display("[MRS %m][RTLThrottle] enable=%0d domain=%0d selected_domain=%0d domain_match=%0d max_delay=%0d fixed_delay=%0d seed=%0d events=%0d added_delay_cycles=%0d handshakes=%0d",
               enable_throttle, Domain, selected_domain, domain_match, max_delay, fixed_delay, seed,
               delay_events_q, delay_cycles_q, handshakes_q);
    end
  end
`endif

endmodule
