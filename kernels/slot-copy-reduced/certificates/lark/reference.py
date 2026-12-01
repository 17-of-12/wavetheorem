import torch


def reference(bank, dst):
    s0 = bank.select(0, 0)
    return torch.stack(
        [
            dst.select(0, 0),
            s0,
            dst.select(0, 2),
            dst.select(0, 3),
            dst.select(0, 4),
            dst.select(0, 5),
            dst.select(0, 6),
            dst.select(0, 7),
        ],
        dim=0,
    )
