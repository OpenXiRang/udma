package Udma;

import Vector::*;
import ConfigReg::*;
import RegIf::*;
import UdmaRegs::*;

typedef struct {
  Bool contMode;
} UdmaCfg deriving (Bits, Eq);

interface UdmaIfc#(numeric type aw, numeric type dw, numeric type channels);
  interface RegIf#(aw, dw) regs;
  (* always_ready *) method Bool irq;
endinterface

module mkUdma#(UdmaCfg cfg)(UdmaIfc#(aw, dw, channels))
    provisos (Mul#(TDiv#(dw, 8), 8, dw), Add#(_a, 8, aw), Add#(_w0, 32, dw));

  UdmaRegsIfc#(aw, dw) r <- mkUdmaRegs;
  Integer nCh = valueOf(channels);
  Bit#(16) nc16 = fromInteger(nCh);

  Vector#(8, Reg#(Bit#(32))) ptrR <- replicateM(mkConfigReg(0));
  Vector#(8, Reg#(Bit#(32))) remR <- replicateM(mkConfigReg(0));
  Reg#(Bit#(3))  actChR <- mkConfigReg(0);
  Reg#(Bool)     busyR  <- mkConfigReg(False);
  Reg#(Bool)     doneR  <- mkConfigReg(False);
  Reg#(Bool)     contR  <- mkConfigReg(False);
  Reg#(Bit#(8))  beatsR <- mkConfigReg(0);

  Reg#(Bool)     cmdP[2] <- mkCReg(2, False);
  Reg#(Bit#(8))  cmdV[2] <- mkCReg(2, 0);

  (* no_implicit_conditions, fire_when_enabled *)
  rule drive_regs;
    Bit#(3) sel = r.ch_sel[2:0];
    r.arch_id_in(32'h0600_008D);
    r.cap_in({ 15'b0, pack(cfg.contMode), nc16 });
    r.version_in(32'h0001_0000);
    r.cur_ptr_in(ptrR[sel]);
    r.rem_bytes_in(remR[sel]);
    r.sts_in({ 16'b0, beatsR, 6'b0, pack(busyR), pack(doneR) });
  endrule

  rule step_udma;
    if (cmdP[0]) begin
      cmdP[0] <= False;
      if (cmdV[0] == 8'h02) begin
        doneR <= False;
        busyR <= False;
      end else if (cmdV[0] == 8'h01) begin
        Bit#(3) sel = r.ch_sel[2:0];
        actChR <= sel;
        ptrR[sel] <= r.saddr;
        remR[sel] <= r.tx_size;
        contR  <= cfg.contMode && (r.ch_cfg[0] == 1'b1);
        busyR  <= (r.tx_size != 0);
        doneR  <= (r.tx_size == 0);
      end
    end else if (busyR) begin
      Bit#(32) rem = remR[actChR];
      Bit#(32) stepB = (rem >= 4) ? 4 : rem;
      Bit#(32) nRem = rem - stepB;
      Bool reload = (nRem == 0) && contR;
      ptrR[actChR] <= reload ? r.saddr : (ptrR[actChR] + stepB);
      remR[actChR] <= reload ? r.tx_size : nRem;
      beatsR <= beatsR + 1;
      if (nRem == 0) begin
        doneR <= True;
        if (contR) begin
          contR <= False; // complete one auto-reload cycle cleanly
          busyR <= (r.tx_size != 0);
        end else begin
          busyR <= False;
        end
      end
    end
  endrule

  interface RegIf regs;
    method ActionValue#(RegRsp#(dw)) access(RegReq#(aw, dw) req);
      Bit#(8) a = truncate(req.addr);
      if (req.write && r.ctrl[0] == 1'b1) begin
        Bit#(32) v = truncate(req.wdata);
        if (a == 8'h14 && v[7:0] != 0) begin
          cmdP[1] <= True;
          cmdV[1] <= v[7:0];
        end
      end
      let rsp <- r.regs.access(req);
      return rsp;
    endmethod
  endinterface

  method Bool irq = doneR && (r.ctrl[1] == 1'b1);
endmodule

endpackage
