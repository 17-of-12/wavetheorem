# Reference implementation for strata-r9700 (harvest package).
#
# This is a placeholder, not a reference: the kernel is HIP C++ (the slice in
# src/kernel.loom), and this package makes no numerical claim about its
# behaviour - every claim in certificates/manifest.json is not_attempted.
# A reference implementation only exists once an obligation is actually
# asserted, which requires the kernel in Loom IR (docs/14) - a hand
# translation of this HIP kernel would be hand_reconstructed at best
# (docs/27).
def reference(*buffers):
    raise NotImplementedError(
        "strata-r9700 is a harvest package: no numerical claim is made, "
        "so no reference is defined"
    )
