"""Independent CPU reference for the paged KV address helpers.

Mirrors @g_kv_offset (B=2048) and @g_kv_offset8 (B=1024) from the deployed
program 9bcdfe18...: page = pos // 16, physical = table[page],
slot = physical * 16 + pos % 16, bytes = (plane * pool + slot) * B.

Address arithmetic only. No floating point, no memory behaviour.
"""

def kv_slot(table, pos):
    return table[pos // 16] * 16 + pos % 16

def kv_bytes(table, plane, pool, pos, b):
    return (plane * pool + kv_slot(table, pos)) * b

def main():
    table = list(range(8))
    assert kv_slot(table, 0) == 0
    assert kv_slot(table, 16) == 16
    assert kv_bytes(table, 0, 16, 5, 2048) == 5 * 2048
    assert kv_bytes(table, 1, 16, 5, 1024) == (16 + 5) * 1024
    print("reference: 4 fixtures pass")

if __name__ == "__main__":
    main()
