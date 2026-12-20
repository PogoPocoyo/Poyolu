# Poyolu performance measurements · 20 December 2026

The 50× target means reducing the entire navigation to 2% of its original time. The tests below separate navigation, injected scripts and filter lookup. No physical iPhone battery measurements were taken.

Baseline [69eca6a](https://github.com/PogoPocoyo/Poyolu/commit/69eca6a68f5b2c1ff206f1b1fd26cc9dbaf99520) · optimised source [2875751](https://github.com/PogoPocoyo/Poyolu/commit/28757517594bf71d579a3619f32e2635be32fd4a) · unsigned iOS build [6cfab38](https://github.com/PogoPocoyo/Poyolu/commit/6cfab387c46f582269155f809fa1f6bab70cae1a) · [raw samples](samples.json)

## iOS Simulator

The test used a simulated iPhone 17 Pro running iOS 26.5 with release builds. The timer starts just before BrowserModel.load and stops at webTabDidFinishLoad. The probe validates the URL, document title, main element and article count after timing. Each table entry pools two runs of 12 loads after warm-up. The second run reverses the build order. Negative changes mean shorter waits.

| Page | Added rules | Before (ms) | After (ms) | Median change | Before p90 (ms) | After p90 (ms) |
|---|---:|---:|---:|---:|---:|---:|
| tiny | 0 | 76.37 | 70.76 | -7.3% | 102.90 | 90.51 |
| feed | 0 | 106.44 | 101.58 | -4.6% | 213.31 | 147.83 |
| wait80 | 0 | 302.10 | 295.01 | -2.3% | 364.08 | 336.67 |
| tiny | 5000 | 66.88 | 85.11 | 27.2% | 93.00 | 151.55 |
| feed | 5000 | 104.70 | 120.29 | 14.9% | 176.51 | 164.11 |
| wait80 | 5000 | 303.61 | 305.91 | 0.8% | 351.08 | 342.97 |

Median waits fell by 2.3–7.3% without added rules and rose by 0.8–27.2% with 5,000 added rules. In the latter case, the tiny page was slower in both rounds, while the feed and delayed page changed direction between rounds. This test does not establish a consistent speedup or identify the cause of the slowdown. The p90 columns use the nearest rank, the 22nd of 24 sorted samples.

The 5,000 synthetic rules target unrelated domains and exercise lookup misses. Zero means no synthetic rules added. The probe disables downloads of filter subscriptions. These local pages omit public DNS, TLS and third-party requests. The simulator compared [69eca6a](https://github.com/PogoPocoyo/Poyolu/commit/69eca6a68f5b2c1ff206f1b1fd26cc9dbaf99520) and [a1abb82](https://github.com/PogoPocoyo/Poyolu/commit/a1abb828e1aa8624213f023387fb7496ee622a8a) before the final change to batching consent scans. The desktop WebKit tests below include that change.

### Why 50× fails for an uncached response

The local server waits at least 80 ms before it sends headers. At the baseline median of 302.10 ms without added rules, 50× would require the page to finish within 6.04 ms. Even zero client work would cap the speedup at 3.78× on this fixture. This bound applies to a fresh response with that delay. A cache hit changes the experiment.

### Rendering work

| Version | Static drift frames in 2 s | Captures during final 2 s |
|---|---|---|
| Before | 62, 60, 40, 63 | 1, 2, 2, 2 |
| After | 0, 0, 0, 0 | 1, 1, 1, 1 |

The probe turns off wallpaper motion, then counts Metal presentations after a one-second settling period. The capture counter covers calls to takeSnapshot during the wait after the final load. Each cell lists all four runs. These counts measure work, with no conversion to watts or battery life.

[Simulator probe](https://github.com/PogoPocoyo/Poyolu/tree/7a282e9655ac455e6e7d0728903ecfd83557592e/Benchmarks) · run [50563401018](https://github.com/PogoPocoyo/Poyolu/actions/runs/50563401018)

## WebKit controls

These tests use one macOS WKWebView with Poyolu’s two page helpers or with both omitted. These figures include WebKit and the local server, and exclude the rest of Poyolu. The tiny page contains one word. The feed has 1,600 articles. The wait80 page adds an 80 ms server delay. Responses are served locally with caching disabled.

Each cell is the median elapsed time in milliseconds from load to didFinish. Each version ran 36 times per page after warm-up, covering all six orders six times.

| Page | Original | Optimised | Bare WebKit | 50× target |
|---|---:|---:|---:|---:|
| tiny | 16.92 | 16.52 | 13.63 | 0.34 |
| feed | 44.05 | 41.25 | 40.01 | 0.88 |
| wait80 | 156.25 | 158.59 | 158.68 | 3.13 |

The optimised feed was within 1.24 ms of bare WebKit. The 50× target for the feed was 0.88 ms, compared with 40.01 ms even with both helpers removed. The bare time is an observation and can vary.

The earlier 15-round trial used a fixed order within each page type. It measured tiny 15.39 → 20.05 ms, feed 30.25 → 47.15 ms, wait80 129.51 → 145.20 ms. Those results are kept separately because run order could affect the comparison. The measurements are descriptive and vary with the runner.

After loading the feed, the test inserts 512 elements and a late cookie banner. The three scan counters record calls to document.querySelector or document.querySelectorAll, calls to feed.querySelectorAll, and whether the banner was hidden. These counters do not measure execution time.

- before · 21 trials, 52 median document queries, 0 median local queries, 21 banners hidden.
- after · 21 trials, 0 median document queries, 1 median local queries, 21 banners hidden.
- bare · 21 trials, 0 median document queries, 0 median local queries, 0 banners hidden.

[WebKit harness](https://github.com/PogoPocoyo/Poyolu/tree/8895ce9c2bc19a2607a9302319628db120df1425/Benchmarks) · balanced run [50563982952](https://github.com/PogoPocoyo/Poyolu/actions/runs/50563982952) · initial run [50563705903](https://github.com/PogoPocoyo/Poyolu/actions/runs/50563705903)

## Scriptlet lookup

The release-mode Swift benchmark compares indexed lookup with a scan of the same parsed rules, checks that the returned invocations match, and alternates which version runs first. Medians cover nine batches of 48 hostnames. The index is built once per rule generation.

| Dataset | Rules | Build index (ms) | Scan 48 hosts (ms) | Indexed 48 hosts (ms) | Lookup speedup |
|---|---:|---:|---:|---:|---:|
| synthetic | 5000 | 1.144 | 41.860 | 0.067 | 621.7× |
| subscription | 1506 | 0.574 | 21.952 | 0.097 | 225.7× |

The subscription was the uBlock filters list with SHA-256 `2f18e5d8be2b2078d0851bcd12c627c336b60fe53a563a777dc3f8da69494a1e`. The faster lookup saves about 0.455 ms per hostname on average across the median batches. Other navigation costs remain.

[Benchmark code](https://github.com/PogoPocoyo/Poyolu/blob/28757517594bf71d579a3619f32e2635be32fd4a/Benchmarks/RuleLookup.swift) · build and 126 passing core tests [50563613714](https://github.com/PogoPocoyo/Poyolu/actions/runs/50563613714)

IPA SHA-256 `4ddfe864c8ea39d825d479b58d7ce59b417c82522ac9ddf69613defab3b957dd`
