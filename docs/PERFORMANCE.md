# SORA 0.3.0 unlimited fast-forward

Apple M3 Max, 36 GB. The native bridge ran muted in a temporary data directory with VSync on, MetalFX upscaling and interpolation off, and audio stretching off. Each backend restored its own scene at each scale. Each sample checked the active renderer, internal scale, core limit of zero and zero requested target. The 400 × 480 offscreen layer stayed constant.

Awakening uses the first tactical map with the Wait command open. Strange Journey Redux uses the interactive news dialogue in the prologue. Both scenes wait for input. These short measurements cannot predict action-heavy battles, exploration or thermally sustained performance.

Reported peak sustained speed is the highest time-weighted mean over three consecutive intervals of roughly 0.66 s from five measurements. Other columns use that same window. Game FPS counts guest top-screen swaps. Output FPS counts submissions to the host presentation path, including any subsequently dropped frames. Physical panel refresh was not measured. Process CPU uses 100% per logical core. GPU readings sample system-wide AGX device utilization via ioreg every 0.32 s and include unrelated display activity.

| Game | Backend | Scale | Speed | Game FPS | Output FPS | CPU | GPU |
|---|---|---:|---:|---:|---:|---:|---:|
| Awakening | Metal | 1× | 3133.1% | 1874.6 | 120.1 | 131.5% | 99.0% |
| Awakening | Vulkan | 1× | 3009.9% | 1800.5 | 59.0 | 137.9% | 99.0% |
| Awakening | Metal | 3× | 3116.0% | 1864.3 | 119.7 | 132.1% | 100.0% |
| Awakening | Vulkan | 3× | 3002.4% | 1796.4 | 59.0 | 139.6% | 99.2% |
| Awakening | Metal | 6× | 1215.9% | 727.5 | 120.0 | 83.4% | 100.0% |
| Awakening | Vulkan | 6× | 1331.3% | 796.5 | 57.5 | 119.2% | 100.0% |
| Strange Journey Redux | Metal | 1× | 2591.8% | 775.4 | 120.0 | 109.9% | 59.2% |
| Strange Journey Redux | Vulkan | 1× | 2551.3% | 763.2 | 58.4 | 122.0% | 58.7% |
| Strange Journey Redux | Metal | 3× | 2568.9% | 768.5 | 120.0 | 110.3% | 77.6% |
| Strange Journey Redux | Vulkan | 3× | 2535.7% | 758.6 | 58.5 | 122.7% | 76.5% |
| Strange Journey Redux | Metal | 6× | 2543.7% | 761.0 | 120.0 | 110.3% | 100.0% |
| Strange Journey Redux | Vulkan | 6× | 2335.1% | 698.5 | 58.0 | 121.8% | 100.0% |

## Interpretation

The old ~200% plateau also appeared with VSync disabled. Samples showed Metal waiting for a free frame while nextDrawable slept, and Vulkan waiting on its scheduler while MoltenVK acquired a drawable. The upstream 200% turbo preference is unused by SORA. A zero frame limit returns before guest pacing sleeps. Audio stretching was disabled in the benchmark.

Above normal speed, Metal omits a host composite if no output frame is free. Vulkan coalesces submissions at up to 60 Hz because queue submission itself can block. GPU command submission, synchronization for guest resources, screenshots, rasterizer ticks and guest frame timing remain active. A separate 300% check produced 299.6–300.7% and returned to a 100% target on release.

Small differences between 1× and 3× suggest limited scaling benefit at low resolution. The dialogue uses roughly one CPU core of aggregate work, consistent with serial emulation costs. The 6× tactical scene shows strong GPU pressure with much lower guest throughput and full reported GPU utilization. CPU percentages alone cannot locate a specific thread bottleneck. GPU fences, worker waits and drawable availability still affect throughput. Deeper CPU/GPU profiling is deferred to 0.4.0.

## Earlier 0.2.0 observations

M3 Max, muted offscreen execution. Short observations include initialization and vary with the sampled scene.

| Title | Backend | Emulated FPS | Speed | Unlimited sample |
|---|---|---:|---:|---:|
| Awakening | Metal | 59.9 | 99.9% | 202.8% |
| Awakening | Vulkan | 59.8 | 99.9% | 196.9% |
| Strange Journey Redux | Metal | 29.9 | 100.1% | 202.5% |
| Strange Journey Redux | Software | 29.8 | 99.8% | — |

These observations do not establish renderer superiority or sustained gameplay speed. Separate presentation rate from guest speed in future profiling.

## 0.3.1 regression check

At the Awakening opening battle dialogue, Metal 3× unlimited measured 3189.6% on 0.3.0 and 3222.0% on the 0.3.1 candidate with the same short sampling method. Guest FPS was 954.0 and 963.9 respectively. Output submissions were 119.8 and 119.5 per second. No obvious slowdown in this sample. The difference is too small to claim a speedup.

## 0.4.0 Metal display effects

Awakening, isolated battle state, 3× internal, unlimited, best consecutive two seconds of each short run. Baseline 2916% (872 game FPS), FXAA + CAS 2469% (738), fast-forward bypass 3003% (898). The 400×480 offscreen target received about 120 submissions/s in all three runs. These are short local samples with run-to-run variance. Display refresh and full-window GPU cost were outside this test.

## 0.4.1 Metal · Awakening avatar setup

Unlimited, 6× internal, 400×480 offscreen, five consecutive intervals totaling about 3.33 seconds per setting. Mean emulated FPS was 522 with texture filters off, 507 with RPG Remaster and 506 with RPG Remaster Sharp. About 120 frames/s submitted. These short measurements exclude initial texture reconstruction and do not predict Retina window or battle performance.
