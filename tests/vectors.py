"""Reference model, independent streaming check and reusable batch files (stdlib only)."""
import argparse
from itertools import chain, product
from pathlib import Path
from random import Random

MAX = 65535


def reference(a):
    assert len(a) == 16
    return sum(a) // 16, max(a) - min(a), sum(abs(x-y) for x, y in zip(a, a[1:]))


def word(a):
    mean, span, tv = reference(a)
    return mean + (span << 16) + (tv << 32)


def stream(samples):
    for i, x in enumerate(samples):
        if i % 16 == 0:
            total = variation = 0
            low = high = prev = x
        low, high = min(low, x), max(high, x)
        total += x
        variation += x - prev if x >= prev else prev - x
        prev = x
        if i % 16 == 15:
            assert max(total, variation) < 1 << 20
            yield (total >> 4) | ((high-low) << 16) | (variation << 32)


def original():
    rng = Random(6463)
    blocks = list(product([0, 16], repeat=16))
    blocks.extend(tuple(rng.randrange(65536) for _ in range(16)) for _ in range(10000))
    blocks.extend([(0,)*16, (MAX,)*16, (0, MAX)*8, (MAX, 0)*8])
    for i in range(0, len(blocks), 4096):
        yield 'original_' + str(i//4096), list(chain.from_iterable(blocks[i:i+4096]))


def cases(full):
    step = [0]*8 + [16]*8
    alt = [0, 16]*8
    assert reference(step) == (8, 16, 16)
    assert reference(alt) == (8, 16, 240)
    assert reference(step[::-1]) == reference(step)
    assert reference([MAX, 0]*8) == (32767, MAX, 983025)
    assert reference([MAX]*16) == (MAX, 0, 0)
    yield 'step', step
    yield 'flat_boundary', [0]*16 + [MAX]*16
    yield 'matched', step + alt + step[::-1]
    yield 'extremes', [MAX, 0]*8 + [0, MAX]*8 + [1]*15 + [0] + [0]*15 + [MAX]
    yield 'ramps', list(range(16)) + list(reversed(range(16)))
    yield 'repeat', step
    rng = Random(9143)
    for n in (16, 256, 4096, 65536):
        yield 'bench_' + str(n), [rng.randrange(65536) for _ in range(n)]
    if full:
        yield from original()


def build(path, full):
    path.parent.mkdir(exist_ok=True, parents=True)
    valid = blocks = 0
    # Invalid commands carry no payload. Include a multiple of 16 above the limit.
    bad = (0, 1, 15, 17, 65535, 65537, 65552, 4294967295)
    with path.open('w') as out:
        for i, (name, xs) in enumerate(cases(full)):
            if i == 2:
                for n in bad:
                    print('bad_' + str(n), n, 1, file=out)
            n = len(xs)
            assert 16 <= n <= 65536 and n % 16 == 0
            expected = [word(xs[j:j+16]) for j in range(0, n, 16)]
            if expected != list(stream(xs)):
                raise ValueError(name)
            print(name, n, 0, file=out)
            for j, y in enumerate(expected):
                print(*xs[16*j:16*j+16], y, file=out)
            blocks += len(expected)
            valid += 1
        print('END', 0, 0, file=out)
    print(f'Python PASS  valid_jobs={valid}  invalid_vectors={len(bad)}  blocks={blocks}'
          f'  samples={16*blocks}  seeds=6463,9143')
    print('Step and reverse both (8,16,16). Alternating (8,16,240). Maximum TV 983025.')


if __name__ == '__main__':
    parser = argparse.ArgumentParser()
    parser.add_argument('path', type=Path)
    parser.add_argument('--quick', action='store_true', help='Omit the 75,540-block regression')
    args = parser.parse_args()
    build(args.path, not args.quick)
