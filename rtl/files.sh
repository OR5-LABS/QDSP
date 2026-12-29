# rtl/files.sh - RTL of the core in compile order. R = repository root.
G=$R/shared/three_sipp_esr/rtl
QDSP_RTL="$G/three_sipp_esr_pkg.sv $G/three_sipp_esr_regfile.sv $G/three_sipp_esr_immgen.sv $G/three_sipp_esr_rvc.sv $G/three_sipp_esr_csr.sv
$R/rtl/qdsp_pkg.sv $R/rtl/qdsp_fetch.sv $R/rtl/qdsp_div.sv $R/rtl/qdsp_alu.sv $R/rtl/qdsp_dsp.sv $R/rtl/qdsp_core.sv"
