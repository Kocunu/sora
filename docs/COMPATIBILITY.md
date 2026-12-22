# Local compatibility observations

| Title | Scope |
|---|---|
| Fire Emblem Awakening | Metal and Vulkan reached the title screen with guest key input. Save and load passed on both. Metal also passed a separate-process state reload, permanent file backup and rejection of deliberately damaged data. |
| Strange Journey Redux | Metal and software startup checked. Story progression and restoration remain open. |

Two supported DLC samples installed into isolated storage. Repeated installation was detected and encrypted samples were rejected. A synthetic archive exercised pack switching and validation. Actual HD textures, update replacement and extended play remain unverified. No game files or captures belong in this repository.

## 0.4.0 graphics

Local offscreen Metal comparisons used fixed guest frames from isolated snapshots. Awakening covered the opening battle at 1×, 3×, 4×, 8×, 10× and 12× plus the tactical map. Strange Journey Redux covered early dialogue and small type. Compare texture filters at fixed 3× geometry. Native screenshots reflect render targets, independent of panel scaling. Other backends retain their own filtering paths.

## 0.3.1 Metal accuracy

The offscreen harness restored an isolated 0.3.0 snapshot from the tactical phase and issued identical guest inputs to attack with Chrom. For cross-backend diagnostics only, the harness adapted the renderer field on a disposable copy. The compressed guest payload was identical. Shipping builds still enforce renderer identity. The comparison used frame 1490 after restore at guest time 589801751 µs, Validar dialogue with 41 and 39 HP. Loading directly at the dialogue hid most of the discrepancy.

| Internal scale | Old Metal vs Vulkan | New Metal vs Vulkan |
|---|---:|---:|
| 1× | 14.174% | 0.456% |
| 3× | 13.721% | 0.430% |
| 4× | 16.052% | 0.091% |

These are top-screen pixels with any RGB channel differing by over 16 of 255, without resizing. A 4× A/B test in one binary changed only the mip view and measured 15.958% vs 0.091%. Metal previously exposed all levels to the transfer sampler when reading level zero. Vulkan specifies a single source subresource. The correction restores highlights on the window, sword and character. Software provided a qualitative 1× check after loading directly at the dialogue. The specific intense yellow veil remains unconfirmed. A separate 3× frame during Chrom’s attack showed 0.531% of pixels over the same threshold. Keep captures local.

## 0.3.0 checks

A state created with 0.2.0 commit 56d988ee0 loaded on Metal in the candidate. This was the only earlier revision explicitly accepted in that build. Old development snapshots and reverse compatibility are unsupported. The archive schema, title ID, file path, size, modification time, installed version, renderer, CPU clock, model, JIT and payload integrity still have to match. Use trusted local states only.

The headless bridge switched from Awakening to Strange Journey Redux and stopped the second game while paused. Metal and Vulkan reached the same Awakening main menu. An isolated synthetic pack visibly substituted test pixels on both renderers. Metal side-by-side output was captured. A synthetic SD export round trip exercised recovery and rejected altered files, unsafe links and mismatched titles.

## 0.4.1 Metal texture comparisons

Isolated 0.4.0 snapshots, matched guest timestamps of 101434986 µs for Awakening avatar setup and 231640124 µs for Strange Journey Redux dialogue. Inspected A4 glyph atlases in both titles. Compared 1×/6×/12× with 6× filtered results, then CAS 25/40/60%, FXAA and the tuned profile. Cached and uncached Awakening results matched, as did CAS at 0% and the unsharpened profile. A headless 2× layer reported 800×960 for 400×480 points. No physical panel capture. All images stay local.
