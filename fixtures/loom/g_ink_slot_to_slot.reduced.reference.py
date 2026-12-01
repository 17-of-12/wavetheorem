import torch

# Intended semantics of the specialized kernel (ss=0, ds=1):
#   dst[1, tok, ch, k] = bank[0, tok, ch, k]
# and dst's other slots are not written (preserved in hardware). The task's
# single-role model names exactly one value per output cell, so this
# reference fills the unwritten slots with bank's slot 0 as a defined
# convention; preflight refuses before this reference is ever compared
# (uninitialized-output: the kernel writes a strict subset of dst).
def reference(bank):
    slot0 = bank.select(0, 0).reshape(1, 1, 96, 4)
    return slot0.repeat_interleave(8, dim=0)
