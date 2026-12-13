"""Transport block size (TBS) of an NR PDSCH, as in 3GPP TS 38.214 section 5.1.3.2, for the "5G potential" chart.

Only the part of the procedure needed here: N_info > 3824 (large blocks), and no xOverhead. One transport block per
slot; rate = TBS x slots per second. Run this file to print the steps of the chart.
"""
import math

# MCS tables, TS 38.214 Table 5.1.3.1-1 (64-QAM) and 5.1.3.1-2 (256-QAM): (modulation order Qm, code rate x 1024)
MCS_64QAM_28 = (6, 948)    # MCS 28 of Table 1: the top of the table we run (srsRAN's default, max MCS 28)
MCS_256QAM_27 = (8, 948)   # MCS 27 of Table 2: the top of the 256-QAM table


def tbs_nr(n_prb, n_symb, dmrs_symb, mcs=MCS_64QAM_28, layers=1):
    """TBS in bits. dmrs_symb: DMRS symbols per slot, each taking all 12 subcarriers of the PRB (2 CDM groups
    without data, as with DCI 1_0, which srsUE needs)."""
    qm, r1024 = mcs
    n_re_prb = min(156, 12 * n_symb - 12 * dmrs_symb)
    n_info = n_re_prb * n_prb * (r1024 / 1024) * qm * layers
    if n_info <= 3824:
        raise ValueError("small blocks (N_info <= 3824) are not handled here")
    n = math.floor(math.log2(n_info - 24)) - 5
    n_info_q = max(3840, 2 ** n * round((n_info - 24) / 2 ** n))
    if r1024 / 1024 <= 1 / 4:
        c = math.ceil((n_info_q + 24) / 3816)
    elif n_info_q > 8424:
        c = math.ceil((n_info_q + 24) / 8424)
    else:
        c = 1
    return 8 * c * math.ceil((n_info_q + 24) / (8 * c)) - 24


def mbps(tbs_bits, slots_per_s):
    return tbs_bits * slots_per_s / 1e6


# The T15 check: the gNB's scheduler log showed a 7941-byte block at 20 MHz, MCS 28, 96 PRB, 13 symbols, 3 DMRS
# (docs/t15_radio_experiments.md). The formula must give the same, or nothing else in the chart can be trusted.
assert tbs_nr(96, 13, 3) == 7941 * 8, tbs_nr(96, 13, 3)

# LTE, TS 36.213 Table 7.1.7.2.1-1 (one layer) and 7.1.7.2.2-1 (two layers): I_TBS 26 (MCS 28), 100 PRB.
LTE_20MHZ_1LAYER_BITS = 75376
LTE_20MHZ_2LAYER_BITS = 149776


def steps():
    """(label, Mbit/s, kind) for the chart. Left: our 20 MHz cell, the measured rate, then each 5G-side limit removed,
    with 64-QAM so it compares with 4G like for like. Right: features beyond that (also in LTE-Advanced, except the
    100 MHz carrier)."""
    s15 = 1000   # 15 kHz subcarriers: 1000 slots per second
    s30 = 2000   # 30 kHz (the usual for 100 MHz in band n78): 2000 slots per second
    left = [
        ("Measured (T15): 96 of 106 PRB,\n3 DMRS symbols, 64-QAM, 1 layer", None, "measured"),
        ("Calculated, as run", mbps(tbs_nr(96, 13, 3), s15), "calc"),
        ("+ the full band (106 PRB)", mbps(tbs_nr(106, 13, 3), s15), "calc"),
        ("+ 1 DMRS symbol instead of 3", mbps(tbs_nr(106, 13, 1), s15), "calc"),
        ("+ 2 MIMO layers (64-QAM)", mbps(tbs_nr(106, 13, 1, layers=2), s15), "calc"),
    ]
    right = [
        ("5G, 20 MHz, 2 layers, 64-QAM", mbps(tbs_nr(106, 13, 1, layers=2), s15)),
        ("+ 256-QAM", mbps(tbs_nr(106, 13, 1, MCS_256QAM_27, 2), s15)),
        ("+ 4 MIMO layers", mbps(tbs_nr(106, 13, 1, MCS_256QAM_27, 4), s15)),
        ("A real n78 cell: 100 MHz (273 PRB,\n30 kHz), 256-QAM, 4 layers", mbps(tbs_nr(273, 13, 1, MCS_256QAM_27, 4), s30)),
    ]
    return left, right


if __name__ == "__main__":
    left, right = steps()
    for label, v, kind in left:
        print(f"{kind:9} {label.replace(chr(10), ' '):70} {v if v is None else round(v, 1)}")
    for label, v in right:
        print(f"{'calc':9} {label.replace(chr(10), ' '):70} {round(v, 1)}")
    print("LTE 20 MHz, 1 layer:", LTE_20MHZ_1LAYER_BITS / 1000, "Mbit/s; 2 layers:", LTE_20MHZ_2LAYER_BITS / 1000)
