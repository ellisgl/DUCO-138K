"""SHA-1 reference model for the DUCO-S1 core."""
import hashlib
import struct

M = 0xFFFFFFFF
IV = (0x67452301, 0xEFCDAB89, 0x98BADCFE, 0x10325476, 0xC3D2E1F0)
K = (0x5A827999, 0x6ED9EBA1, 0x8F1BBCDC, 0xCA62C1D6)
LAST_W = 75                       # last schedule word the early exit needs


def rotl(x, n):
    return ((x << n) | (x >> (32 - n))) & M


def target_a76(expected_hex):
    """Round-76 'a' of the expected digest: H4 = IV4 + rotl30(a76)."""
    h4 = int(expected_hex[32:40], 16)
    return rotl((h4 - IV[4]) & M, 2)


def block(last_hash, nonce):
    m = (last_hash + str(nonce)).encode()
    return list(struct.unpack(">16I", m + b"\x80" + bytes(55 - len(m)) +
                              struct.pack(">Q", 8 * len(m))))


def schedule(w, n=80):
    w = list(w)
    for t in range(16, n):
        w.append(rotl(w[t-3] ^ w[t-8] ^ w[t-14] ^ w[t-16], 1))
    return w


def f(t, b, c, d):
    if t < 20:
        return (b & c) | (~b & d & M)
    if 40 <= t < 60:
        return (b & c) | (b & d) | (c & d)
    return b ^ c ^ d


def a_after(w, rounds):
    a, b, c, d, e = IV
    for t in range(rounds):
        a, b, c, d, e = ((rotl(a, 5) + f(t, b, c, d) + e + K[t // 20] + w[t]) & M,
                         a, rotl(b, 30), c, d)
    return a


def a76(last_hash, nonce):
    return a_after(schedule(block(last_hash, nonce)), 76)


def digest(last_hash, nonce):
    return hashlib.sha1((last_hash + str(nonce)).encode()).hexdigest()


def split(last_hash, nonce):
    """(V, C) schedules: V carries only the digit nibbles, C everything else."""
    w = block(last_hash, nonce)
    s = str(nonce)
    v = [0] * 16
    for i, ch in enumerate(s):
        v[10 + i // 4] |= int(ch) << (24 - 8 * (i % 4))
    c = [a ^ b for a, b in zip(w, v)]
    return schedule(v), schedule(c)


if __name__ == "__main__":
    import random
    for _ in range(300):
        lh = "%040x" % random.getrandbits(160)
        n = random.choice([0, 7, 10, 99, random.randrange(10**9), random.randrange(10**5)])
        assert a76(lh, n) == target_a76(digest(lh, n))
        v, c = split(lh, n)
        assert [a ^ b for a, b in zip(v, c)] == schedule(block(lh, n))
    live = [0] * 80
    for _ in range(400):
        v, _c = split("0" * 40, random.randrange(10**8, 10**9))
        live = [a | b for a, b in zip(live, v)]
    print("ok; live V bits per word:", [bin(x).count("1") for x in live[10:76]])
