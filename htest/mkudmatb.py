"""uDMA behavioral testbench: multi-channel pointer advance, beat count, and done IRQ."""
import json
import pathlib
import sys

out = pathlib.Path(sys.argv[1] if len(sys.argv) > 1 else ".").resolve()
out.mkdir(parents=True, exist_ok=True)
cfg = json.loads(sys.argv[2]) if len(sys.argv) > 2 else {}
label = cfg.get("label", "")
k = cfg.get("knobs") or {}
ch = int(k.get("channels", 4))
cm = bool(k.get("contMode", True))

(out / f"Udma{label}Tb.bsv").write_text(f'''package Udma{label}Tb;

import ConfigReg::*;
import RegIf::*;
import Udma::*;

(* synthesize *)
module mkUdma{label}Tb(Empty);
  UdmaIfc#(8, 32, {ch}) dut <- mkUdma(UdmaCfg {{ contMode: {str(cm).title()} }});
  Reg#(Bit#(8)) step <- mkConfigReg(0);
  Reg#(Bool) bad <- mkConfigReg(False);
  Reg#(Bool) irqObs <- mkConfigReg(False);
  Reg#(Bit#(16)) wdCyc <- mkConfigReg(0);

  rule watchdog;
    wdCyc <= wdCyc + 1;
    if (wdCyc > 500) begin $display("FAIL TIMEOUT UdmaTb"); $finish(1); end
  endrule

  rule obs_irq;
    irqObs <= dut.irq;
  endrule

  rule run;
    Bool failNow = False;
    case (step)
      0: noAction;
      1: begin
        let _ <- dut.regs.access(RegReq {{ addr: 8'h00, write: True, wdata: 32'h3, wstrb: 4'hF }});
      end
      2: begin
        let _ <- dut.regs.access(RegReq {{ addr: 8'h04, write: True, wdata: 32'd1, wstrb: 4'hF }}); // ch 1
      end
      3: begin
        let _ <- dut.regs.access(RegReq {{ addr: 8'h08, write: True, wdata: 32'h1000_0000, wstrb: 4'hF }});
      end
      4: begin
        let _ <- dut.regs.access(RegReq {{ addr: 8'h0C, write: True, wdata: 32'd16, wstrb: 4'hF }}); // 16 bytes -> 4 beats
      end
      5: begin
        let _ <- dut.regs.access(RegReq {{ addr: 8'h14, write: True, wdata: 32'h1, wstrb: 4'hF }}); // enqueue
      end
      14: begin
        let p  <- dut.regs.access(RegReq {{ addr: 8'h18, write: False, wdata: 0, wstrb: 4'hF }});
        let rm <- dut.regs.access(RegReq {{ addr: 8'h1C, write: False, wdata: 0, wstrb: 4'hF }});
        let st <- dut.regs.access(RegReq {{ addr: 8'h20, write: False, wdata: 0, wstrb: 4'hF }});
        if (!irqObs || p.rdata != 32'h1000_0010 || rm.rdata != 0 || st.rdata[15:8] != 8'd4) begin
          $display("FAIL udma p=%08h rm=%d st=%08h irq=%b", p.rdata, rm.rdata, st.rdata, irqObs); failNow = True;
        end
      end
      default: if (step >= 16) begin
        if (bad || failNow) $finish(1);
        else begin $display("PASS UdmaTb"); $finish(0); end
      end
    endcase
    if (failNow) bad <= True;
    step <= step + 1;
  endrule
endmodule

endpackage
''', encoding="utf-8", newline="\n")
