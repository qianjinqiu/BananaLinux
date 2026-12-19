// rtc-lazy-sim: core.rtc_lazy's closed-form scheduler against melonDS's per-tick recurrence (impl-core.md).
//
//   g++ -O2 -std=c++17 -o rtc-lazy-sim rtc-lazy-sim.cpp && ./rtc-lazy-sim
//
// Simulates, side by side, over 2e6 ticks (~2 minutes of emulated time) with random observation points, mode
// switches and reloads:
//   * melonDS's way: an event per tick (t_{k+1} = t_k + ((33513982 + e_k) >> 15), e_{k+1} = (33513982 + e_k) &
//     0x7FFF), ClockCount counting every tick, the boundary effects at the ticks they hang on;
//   * the lazy scheme: the closed forms of RTC::RunTicks/ScheduleNext/LazyLoadBase (src/RTC.cpp, copied here:
//     if the source changes, re-copy), the effects applied at the same tick indices when first observed.
// Every observation checks ClockCount, TimerError, the pending event's time and tick index, and the sequence of
// applied effect ticks. Exit 0: the same everywhere.
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <vector>

typedef uint64_t u64; typedef uint32_t u32; typedef int32_t s32;
static const u64 N = 33513982, M = 32768;

static u32 now_us = 12345;
static u32 rnd() { now_us = now_us * 1103515245u + 12345u; return now_us >> 9; }

// ---------- melonDS's way ----------
static u32 m_clock = 0; static u32 m_err = 0; static u64 m_evt = 0; static int m_mode = 0;
static std::vector<u64> m_effects; // the tick indices whose effects were applied
static void m_sched(bool first, u64 at) { u64 sc = N + m_err; m_err = (u32)(sc & (M - 1)); m_evt = at + (sc >> 15); (void)first; }
static void m_fire(u64 now)
{
    while (m_evt <= now)
    {
        m_clock++;
        const bool second = !(m_clock & 0x7FFF), carry4 = (m_clock & 0x7FFF) == 4;
        const bool grid = (m_mode == 1 || m_mode == 5) && !(m_clock & 0x3FF);
        const bool mark = (m_mode == 7) && ((m_clock & 0x7FFF) == 256) && m_clock != 0;
        if (second || carry4 || grid || mark) m_effects.push_back(m_clock);
        m_sched(false, m_evt);
    }
}

// ---------- the lazy scheme (copied from src/RTC.cpp) ----------
static u32 l_clock = 0; static s32 l_err = 0; static u64 l_tbt = 0; static u32 l_param = 0; static int l_mode = 0;
static std::vector<u64> l_effects;
static u64 l_evt = 0; static bool l_have_evt = false;
static void l_RunTicks(u64 now)
{
    if (now < l_tbt) return;
    const u64 e = (u64)l_err;
    const u64 k = 1 + (M * (now - l_tbt) + (M - 1) - e) / N;
    const u64 base = l_clock;
    for (u64 b = base + 1; b < base + k; )
    {
        u64 j;
        {
            const u64 m3 = b % 32768;
            u64 cand = (m3 == 0) ? b : b + (32768 - m3);
            u64 cand4 = (m3 <= 4) ? b + (4 - m3) : b + (32768 - m3 + 4);
            j = cand < cand4 ? cand : cand4;
            if (l_mode == 1 || l_mode == 5)
            {
                const u64 m10 = b % 1024;
                const u64 cand10 = (m10 == 0) ? b : b + (1024 - m10);
                if (cand10 < j) j = cand10;
            }
            else if (l_mode == 7)
            {
                const u64 cand256 = (m3 <= 256) ? b + (256 - m3) : b + (32768 - m3 + 256);
                if (cand256 < j) j = cand256;
            }
        }
        if (j > base + k) break;
        l_clock = (u32)j;
        l_effects.push_back(j);
        b = j + 1;
    }
    const u64 lastTime = l_tbt + ((k - 1) * N + e) / M;
    const u64 eLast = (e + (k - 1) * N) & (M - 1);
    l_clock = (u32)(base + k);
    l_err = (s32)((eLast + N) & (M - 1));
    l_tbt = lastTime + ((N + eLast) >> 15);
}
static void l_ScheduleNext()
{
    const u64 cc = l_clock;
    const u64 e = (u64)l_err;
    u64 bestT = 0; u32 bestParam = 0; bool have = false;
    auto consider = [&](u64 r, u64 m)
    {
        u64 k = ((r + m) - (cc % m)) % m;
        if (k == 0) k = m;
        const u64 t = l_tbt + ((k - 1) * N + e) / M;
        if (!have || t < bestT) { have = true; bestT = t; bestParam = (u32)(cc + k); }
    };
    consider(0, 32768);
    consider(4, 32768);
    if (l_mode == 1 || l_mode == 5) consider(0, 1024);
    else if (l_mode == 7) consider(256, 32768);
    l_evt = bestT; l_param = bestParam; l_have_evt = true;
}
static void l_Load(u64 evtTime, u32 param)
{
    const u64 cc = l_clock;
    const u32 diff = param - (u32)cc;
    if (param == 0 || diff == 0 || diff > 32768) { l_tbt = evtTime; return; }
    u64 t = evtTime;
    u64 e = (u64)l_err;
    for (u64 k = cc + 1; k < cc + diff; k++)
    {
        t -= (N + e) >> 15;
        e = (e + N) & (M - 1);
    }
    l_tbt = t;
}

static void die(const char* what, u64 obs)
{
    printf("MISMATCH at obs %llu: %s\n", (unsigned long long)obs, what);
    exit(1);
}

int main()
{
    // both start at tick 0: t_1 = 1022, TimerError = e_1 (ScheduleTimer(true) leaves both, melonDS's rest state)
    m_err = 0; m_clock = 0; m_evt = 0; m_sched(true, 0);
    l_clock = 0; l_err = (s32)(33513982 & (M - 1)); l_tbt = 33513982 >> 15; l_ScheduleNext();
    if (!l_have_evt) die("no schedule", 0);

    u64 now = 0;
    for (int step = 0; step < 40000; step++)
    {
        // advance a random span; the event fires as melonDS's does (per tick), the lazy event when due
        now += 1 + rnd() % 40000;
        m_fire(now);
        while (l_have_evt && l_evt <= now) { l_RunTicks(now); l_ScheduleNext(); }
        // and now and then an RTC command catches up mid-span (the ByteIn hook); the observable-state compare is
        // after a catch-up, which is the product's contract at everything that touches the RTC (ClockCount itself
        // may lag between observations: its only observable effects hang on the boundary ticks)
        l_RunTicks(now);

        if (m_clock != l_clock)
        {
            FILE* df = fopen("/tmp/rtc-sim-dump.txt", "w");
            fprintf(df, "obs=%llu m cc=%llu err=%u evt=%llu | l cc=%llu err=%d tbt=%llu evt=%llu param=%u\n",
                (unsigned long long)now, (unsigned long long)m_clock, m_err, (unsigned long long)m_evt,
                (unsigned long long)l_clock, l_err, (unsigned long long)l_tbt, (unsigned long long)l_evt, l_param);
            fclose(df);
            die("ClockCount", now);
        }
        if ((u32)m_err != (u32)l_err)
        {
            FILE* df = fopen("/tmp/rtc-sim-dump.txt", "w");
            fprintf(df, "obs=%llu m cc=%llu err=%u evt=%llu | l cc=%llu err=%d tbt=%llu evt=%llu param=%u\n",
                (unsigned long long)now, (unsigned long long)m_clock, m_err, (unsigned long long)m_evt,
                (unsigned long long)l_clock, l_err, (unsigned long long)l_tbt, (unsigned long long)l_evt, l_param);
            fclose(df);
            die("TimerError", now);
        }
        if (m_effects != l_effects) die("effect ticks", now);
        // the lazy event must be melonDS's next boundary tick, and at melonDS's time for it
        bool isBoundary = false;
        {
            const u64 j = l_param;
            if (j % 32768 == 0 || j % 32768 == 4) isBoundary = true;
            if ((l_mode == 1 || l_mode == 5) && j % 1024 == 0) isBoundary = true;
            if (l_mode == 7 && j % 32768 == 256) isBoundary = true;
        }
        if (!isBoundary) die("event not a boundary", now);
        // t_j: melonDS's time for tick j = walk from its own state (t of the last fired tick + remaining delays)
        {
            u64 cc = m_clock; u64 tt = m_evt; u32 ee = m_err; // m_evt = t_{cc+1}, m_err = e_cc
            const u64 want = l_param;
            // (tt = t_{cc+1}, ee = the error tick cc+1 leaves: the delays run while the walked tick is below want)
            while (cc + 1 < want) { u64 sc = N + ee; ee = (u32)(sc & (M - 1)); tt += sc >> 15; cc++; }
            if (tt != l_evt)
            {
                FILE* df = fopen("/tmp/rtc-sim-dump.txt", "w");
                fprintf(df, "obs=%llu walk cc=%llu tt=%llu | m cc=%llu err=%u evt=%llu | l cc=%llu err=%d tbt=%llu evt=%llu param=%u\n",
                    (unsigned long long)now, (unsigned long long)cc, (unsigned long long)tt,
                    (unsigned long long)m_clock, m_err, (unsigned long long)m_evt,
                    (unsigned long long)l_clock, l_err, (unsigned long long)l_tbt, (unsigned long long)l_evt, l_param);
                fclose(df);
                die("event time", now);
            }
        }
        // a reload from both kinds of state, now and then
        if (rnd() % 40 == 7)
        {
            // (a lazy session's state: ClockCount, TimerError, the boundary event; everything else re-derived)
            l_clock = m_clock; l_err = (s32)m_err; // (the applied effects stay applied across a reload)
            l_Load(l_evt, l_param);
            // (and an old-style state: param 0, the event at tick ClockCount+1)
            if (rnd() % 2 == 0)
            {
                u64 t1 = m_evt; // (t_{cc+1}, e_cc) from melonDS's state
            l_clock = m_clock; l_err = (s32)m_err; // (the applied effects stay applied across a reload)
                l_Load(t1, 0);
            }
            l_RunTicks(now); l_ScheduleNext();
            if (m_clock != l_clock || (u32)m_err != (u32)l_err) die("ClockCount after reload", now);
            if (m_effects != l_effects) die("effect ticks after reload", now);
        }
        // a mode switch (a status-register write catches up and reschedules)
        if (rnd() % 60 == 5)
        {
            const int modes[5] = {0, 1, 5, 7, 3};
            int m = modes[rnd() % 5];
            m_mode = m; l_mode = m;
            l_RunTicks(now); l_ScheduleNext();
        }
    }
    printf("rtc-lazy-sim: OK (40000 spans, ~%llu ticks, reloads and mode switches)\n", (unsigned long long)now);
    return 0;
}
