"""
Verificacion offline: compara el algoritmo de qrcodegen.c (referencia) con una
transcripcion literal de generer_etapes_qr (qr_stage.vhd).
Convencion: g[ligne][colonne] == modulo(x=colonne, y=ligne).
"""
import random

N = 25
TOTAL = 352


# ------------------------------------------------------------ REFERENCIA (qrcodegen.c)
def c_function_modules():
    f = [[False] * N for _ in range(N)]

    def rect(left, top, w, h):
        for dy in range(h):
            for dx in range(w):
                f[top + dy][left + dx] = True
    rect(6, 0, 1, N); rect(0, 6, N, 1)
    rect(0, 0, 9, 9); rect(N - 8, 0, 8, 9); rect(0, N - 8, 9, 8)
    rect(18 - 2, 18 - 2, 5, 5)           # alineamiento version 2 (centro 18,18)
    return f


def c_mask(m, x, y):
    return [(x + y) % 2 == 0, y % 2 == 0, x % 3 == 0, (x + y) % 3 == 0,
            (x // 3 + y // 2) % 2 == 0, x * y % 2 + x * y % 3 == 0,
            (x * y % 2 + x * y % 3) % 2 == 0,
            ((x + y) % 2 + x * y % 3) % 2 == 0][m]


def c_format_bits(mask):
    data = 1 << 3 | mask                      # ECC LOW -> 01
    rem = data
    for _ in range(10):
        rem = (rem << 1) ^ ((rem >> 9) * 0x537)
    return (data << 10 | rem) ^ 0x5412


def c_reference(bits, mask):
    f = c_function_modules()
    q = [[False] * N for _ in range(N)]
    for i in range(8, N - 8):                 # timing
        q[6][i] = (i % 2 == 0); q[i][6] = (i % 2 == 0)

    def finder(cx, cy):                       # drawLightFunctionModules + dark
        for dy in range(-4, 5):
            for dx in range(-4, 5):
                x, y = cx + dx, cy + dy
                if 0 <= x < N and 0 <= y < N:
                    q[y][x] = max(abs(dx), abs(dy)) in (0, 1, 3)
    finder(3, 3); finder(N - 4, 3); finder(3, N - 4)
    for dy in range(-2, 3):
        for dx in range(-2, 3):
            q[18 + dy][18 + dx] = max(abs(dx), abs(dy)) != 1
    i = 0                                     # drawCodewords
    right = N - 1
    while right >= 1:
        if right == 6:
            right = 5
        for vert in range(N):
            for j in range(2):
                x = right - j
                upward = ((right + 1) & 2) == 0
                y = N - 1 - vert if upward else vert
                if not f[y][x] and i < TOTAL:
                    q[y][x] = bool(bits[i]); i += 1
        right -= 2
    for y in range(N):                        # applyMask
        for x in range(N):
            if not f[y][x] and c_mask(mask, x, y):
                q[y][x] = not q[y][x]
    b = c_format_bits(mask)                   # drawFormatBits
    g = lambda k: (b >> k) & 1 == 1
    for k in range(6): q[k][8] = g(k)
    q[7][8] = g(6); q[8][8] = g(7); q[8][7] = g(8)
    for k in range(9, 15): q[8][14 - k] = g(k)
    for k in range(8): q[8][N - 1 - k] = g(k)
    for k in range(8, 15): q[N - 15 + k][8] = g(k)
    q[N - 8][8] = True
    return q


# ------------------------------------------------------------ VHDL (qr_stage.vhd) literal
def vhdl_mask(n, l, c):
    p = l * c
    return [(l + c) % 2 == 0, l % 2 == 0, c % 3 == 0, (l + c) % 3 == 0,
            ((l // 2) + (c // 3)) % 2 == 0, (p % 2 + p % 3) == 0,
            (p % 2 + p % 3) % 2 == 0, (((l + c) % 2) + p % 3) % 2 == 0][n]


def vhdl_format(n):
    base = (0b01 << 3) | n
    rem = base << 10
    for k in range(14, 9, -1):
        if (rem >> k) & 1:
            rem ^= 0b000010100110111 << (k - 10)
    return ((base << 10) | rem) ^ 0b101010000010010


def vhdl_stage6(n, seq, fixed_direction=False, vhdl_mask_fn=vhdl_mask):
    VIDE, BL, NO = 0, 1, 2
    g = [[VIDE] * N for _ in range(N)]

    def detect(l0, c0):
        for dl in range(-1, 8):
            for dc in range(-1, 8):
                l, c = l0 + dl, c0 + dc
                if 0 <= l < N and 0 <= c < N:
                    if dl in (-1, 7) or dc in (-1, 7): g[l][c] = BL
                    elif dl in (0, 6) or dc in (0, 6): g[l][c] = NO
                    elif dl in (1, 5) or dc in (1, 5): g[l][c] = BL
                    else: g[l][c] = NO
    detect(0, 0); detect(0, N - 7); detect(N - 7, 0)
    for dl in range(-2, 3):
        for dc in range(-2, 3):
            g[18 + dl][18 + dc] = NO if (abs(dl) == 2 or abs(dc) == 2 or (dl == 0 and dc == 0)) else BL
    for pos in range(8, N - 8):
        v = NO if pos % 2 == 0 else BL
        g[6][pos] = v; g[pos][6] = v
    P1 = [(0, 8), (1, 8), (2, 8), (3, 8), (4, 8), (5, 8), (7, 8), (8, 8),
          (8, 7), (8, 5), (8, 4), (8, 3), (8, 2), (8, 1), (8, 0)]
    P2 = [(8, 24), (8, 23), (8, 22), (8, 21), (8, 20), (8, 19), (8, 18), (8, 17),
          (18, 8), (19, 8), (20, 8), (21, 8), (22, 8), (23, 8), (24, 8)]
    for i in range(15):
        g[P1[i][0]][P1[i][1]] = BL; g[P2[i][0]][P2[i][1]] = BL
    g[N - 8][8] = NO
    res = [[g[l][c] != VIDE for c in range(N)] for l in range(N)]
    fb = vhdl_format(n)
    for i in range(15):
        v = NO if (fb >> i) & 1 else BL
        g[P1[i][0]][P1[i][1]] = v; g[P2[i][0]][P2[i][1]] = v
    out = [[(g[l][c] == NO) for c in range(N)] for l in range(N)]
    idx = 0
    droite = N - 1
    while droite >= 1:
        if droite == 6:
            droite = 5
        if fixed_direction:
            up = ((droite + 1) % 4) < 2
        else:
            up = ((droite + 1) % 4) == 0          # tal como esta en el VHDL
        for vert in range(N):
            l = N - 1 - vert if up else vert
            for j in range(2):
                c = droite - j
                if not res[l][c]:
                    col = seq[idx] if idx < TOTAL else 0
                    if idx < TOTAL: idx += 1
                    if vhdl_mask_fn(n, l, c): col = 1 - col
                    out[l][c] = bool(col)
        droite -= 2
    return out, res


def main():
    random.seed(1)
    bits = [random.randint(0, 1) for _ in range(TOTAL)]
    print("Format L/mask0 C   = 0x%04X (esperado 0x77C4)" % c_format_bits(0))
    print("Format L/mask0 VHDL= 0x%04X" % vhdl_format(0))
    fm = c_function_modules()
    _, res = vhdl_stage6(0, bits)
    print("Celdas reservadas distintas C vs VHDL:",
          sum(fm[y][x] != res[y][x] for y in range(N) for x in range(N)))
    for fixed in (False, True):
        print("\n--- VHDL %s ---" % ("CORREGIDO up=((d+1) mod 4)<2" if fixed else "ACTUAL up=((d+1) mod 4)=0"))
        for m in range(8):
            ref = c_reference(bits, m)
            out, _ = vhdl_stage6(m, bits, fixed)
            d = sum(ref[y][x] != out[y][x] for y in range(N) for x in range(N))
            print("mascara %d: %3d modulos distintos de 625" % (m, d))


if __name__ == "__main__":
    main()
