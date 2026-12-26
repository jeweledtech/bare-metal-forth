# Known failures the Python tests carry

`tests/test_doc_drift.py` gate C reads the table below. It asserts that the
backticked names equal every `*_RED_*` identifier in `tests/*.py`, and that
the heading's count equals the row count.

## Python reds (1)

| stage | red | test | what is wrong |
|---|---|---|---|
| SEE | `see1_RED_decompile_prints_cell_addresses` | tests/test_forth83.py | SEE's decompile loop passes print_hex_short the cell's address (EAX), not the xt in it (EBX), forth.asm 2916-2918: it prints addresses, not the words (private TASK_SEE_CELLS, 2026-10-29; XFAIL until fixed) |

## Resolved

2026-10-12: UEFI-1's `uefi1_RED_stick_boots_to_ok_under_ovmf`
(tests/test_uefi_boot.py) passed at UEFI-3 (multiboot2 entry); the test
is now the UEFI-3 gate.
