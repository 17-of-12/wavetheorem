# STUB - replace with an independent CPU reference before any claim may
# leave `not_attempted`.
#
# The reference is the independent oracle the kernel's output is compared
# against (torch tensors in, tensor(s) out, in task.json buffer order).
# Intake checks this file for presence and readability only; it never runs
# it here. A stub must never be quoted as a test result, and a claim must
# never cite this file as evidence.
def reference(*buffers):
    raise NotImplementedError("reference stub: state the kernel's semantics")
