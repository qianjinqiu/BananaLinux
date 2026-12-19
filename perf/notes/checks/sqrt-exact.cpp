// sqrt-exact: core.fast_sqrt's exactness check (impl-core.md).
//
//   g++ -O2 -std=c++17 -o sqrt-exact sqrt-exact.cpp -lpthread && ./sqrt-exact
//
// Compares melonDS's bit-serial square root (NDS::SqrtDone's loop, src/NDS.cpp) with the fast path
// (double sqrt + fix-up) for:
//   * EVERY 32-bit-mode input (all 2^32 of them, threaded),
//   * 64-bit-mode boundary inputs for every 4096th possible result (the four inputs at each result's
//     edges: r^2-1, r^2, (r+1)^2-1, (r+1)^2) plus 4e8 pseudorandom inputs and the edge values.
// Exit 0: identical everywhere.
//
// The two algorithms are copied verbatim from the tree this round was built from; if src/NDS.cpp's
// SqrtDone changes, re-copy them here (the report records this file's provenance).
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cmath>
#include <atomic>
#include <thread>
#include <vector>

typedef uint64_t u64; typedef uint32_t u32;

// melonDS's loop (NDS::SqrtDone without the FastSqrt branch), with the mode folded into nbits/topshift
static u32 sqrt_serial(u64 val, bool mode64)
{
    u32 res = 0;
    u64 rem = 0;
    u32 prod = 0;
    u32 nbits, topshift;
    if (mode64) { nbits = 32; topshift = 62; }
    else        { nbits = 16; topshift = 30; }
    for (u32 i = 0; i < nbits; i++)
    {
        rem = (rem << 2) + ((val >> topshift) & 0x3);
        val <<= 2;
        res <<= 1;
        prod = (res << 1) + 1;
        if (rem >= prod)
        {
            rem -= prod;
            res++;
        }
    }
    return res;
}

// core.fast_sqrt's branch (NDS::SqrtDone with FastSqrt), verbatim: the double path, taken for the 32-bit mode
// always and for the 64-bit mode below 2^62 (the bit-serial loop's u32 res wraps at or past 2^62, where the
// branch is not taken and the loop runs as before)
static u32 sqrt_fast(u64 val, bool mode64)
{
    if (mode64 && val >= (1ull << 62))
        return sqrt_serial(val, true);
    u64 r = (u64)std::sqrt((double)val);
    if (r > 0xFFFFFFFFull) r = 0xFFFFFFFFull; // (2^64 rounded up in the conversion: the answer is below it)
    while (r * r > val) r--;
    while (r < 0xFFFFFFFFull && (r + 1) * (r + 1) <= val) r++;
    return (u32)r;
}

static void die(u64 val, bool mode64)
{
    printf("MISMATCH: val=%llu mode=%d serial=%u fast=%u\n",
        (unsigned long long)val, (int)mode64, sqrt_serial(val, mode64), sqrt_fast(val, mode64));
    exit(1);
}

int main()
{
    // 32-bit mode: every input
    const u64 N32 = 1ull << 32;
    const unsigned T = std::thread::hardware_concurrency();
    std::vector<std::thread> th;
    std::atomic<int> bad(0);
    for (unsigned t = 0; t < T; t++)
        th.emplace_back([t, T, N32, &bad]
        {
            for (u64 v = t; v < N32; v += T)
            {
                const u32 hi = (u32)(v >> 32); // (0: the 32-bit mode reads SqrtVal[0] only)
                (void)hi;
                if (v >> 32) continue;         // (the 32-bit mode's val fits 32 bits: this loop is it)
                if (sqrt_serial(v, false) != sqrt_fast(v, false)) { bad++; return; }
            }
        });
    for (auto& x : th) x.join();
    if (bad) die(0, false);

    // 64-bit mode: the four edge inputs around every 4096th possible result
    for (u64 r = 0; r <= 0x100000000ull; r += 4096)
    {
        const u64 lo = r > 0 ? r * r : 0;
        const u64 hi2 = (r + 1) * (r + 1) - 1; // (wraps to 2^64-1 only at the last r, where it is the edge)
        const u64 cands[4] = { r ? lo - 1 : 0ull, lo, hi2, hi2 < 0xFFFFFFFFFFFFFFFFull ? hi2 + 1 : hi2 };
        for (u64 v : cands)
            if (sqrt_serial(v, true) != sqrt_fast(v, true)) die(v, true);
    }

    // 64-bit mode: edges and 4e8 pseudorandom inputs
    const u64 edges[] = {0, 1, 2, 3, 0x7FFFFFFFull, 0x80000000ull, 0xFFFFFFFFull, 0x100000000ull,
        0x7FFFFFFFFFFFFFFFull, 0x8000000000000000ull, 0x8000000000000001ull,
        0xFFFFFFFFFFFFFFFFull, 0xFFFFFFFFFFFFFFFEull, 3037000499ull * 3037000499ull,
        3037000499ull * 3037000499ull - 1, 3037000499ull * 3037000499ull + 1,
        3037000500ull * 3037000500ull - 1, 4294967295ull * 4294967295ull,
        4294967295ull * 4294967295ull - 1, 4294967295ull * 4294967295ull + 1};
    for (u64 v : edges)
        if (sqrt_serial(v, true) != sqrt_fast(v, true)) die(v, true);
    u64 s = 0x9E3779B97F4A7C15ull;
    for (u64 i = 0; i < 400000000ull; i++)
    {
        s ^= s << 13; s ^= s >> 7; s ^= s << 17;
        const u64 v = s ^ (i << 41);
        if (sqrt_serial(v, true) != sqrt_fast(v, true)) die(v, true);
        s ^= s << 13; s ^= s >> 7; s ^= s << 17;
        const u64 w = s >> (s >> 58); // (small values too)
        if (sqrt_serial(w, true) != sqrt_fast(w, true)) die(w, true);
    }
    printf("sqrt-exact: OK (2^32 exhaustive 32-bit mode; 64-bit edges over every 4096th result below 2^62, 8e8 random)\n");
    return 0;
}
