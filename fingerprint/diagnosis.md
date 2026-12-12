# Why stock Fedora `egis0570` never enrolled on this pad

## What Fedora already does

Host `libfprint-1.94.100` / `fprintd-1.94.5` already bind USB `1c7a:0570`. `fprintd-list` names the device. There is no missing kernel module.

The in-tree driver is a **swipe** assembler:

- It keeps only a 17-row strip from each 57-row frame (`EGIS0570_RFMGHEIGHT`).
- It concatenates strips with movement estimation as if the user swiped.
- This chassis is a **press** pad. A held finger produces five nearly identical 114×57 frames ~20 ms apart, not a swipe.
- Matching is NBIS/BOZORTH3 with `bz3_threshold` 25, which the in-tree comments already call a security joke on this sensor size.

That combination is libfprint issue #418: enumeration works, usable login does not.

## What this overlay changes

1. Press-mode capture: wait for finger, hold several bursts, pick the highest-contrast 114×57 frame, wait for lift.
2. Templates stored as `FPI_PRINT_RAW` (the 114×57 pixels), so they survive reboot. Image-device NBIS serialization would drop the pixels.
3. Clean-room contrast-normalize plus NCC matcher (`egis0570-ridge.c`).
   The pad is landscape 114×57; a finger sits portrait. Official
   Windows driver on this chassis is about 3–4 accepts out of 5;
   that is the quality bar. Independent per-frame Gabor was dropped:
   live re-press scores fell to 0.21–0.40 against threshold 0.48.
   Z-score NCC then passed 2 of 8 live verifies (0.65 and 0.49),
   plus 0.52 during the next install (old .so, first try). A
   bright-pixel mask then dropped full-coverage re-presses
   (`probe_skin` 0.99–1.00, mean ~50) to 0.28–0.38. Live presses
   already light most of the pad; same-hold capture dumps at 40%
   zeros were the wrong proxy. Threshold is 0.30 (host journal
   156 verifies at 0.44 were 41% pass). No vendor DLL. Synthetic
   self-test: `make -C fingerprint/overlay self-test`.

Stock NBIS is the baseline we expect to fail on 114×57. The overlay does not ship it as the login matcher.

## Live enroll log (Phase 2)

Run on the host with the **stock** driver, before install, if you still need a log of the swipe path:

```bash
sudo systemctl stop fprintd.service
sudo G_MESSAGES_DEBUG=all /usr/libexec/fprintd
# other terminal:
fprintd-enroll
```

After the overlay is installed, `fprintd-enroll` should complete 3
press stages (nail / centre / joint). A stage that matches an
already stored strip at ≥ 0.50 is retried. `fprintd-verify` should
accept that finger most of the time (Windows on this pad is about
3–4 out of 5) and reject a different one.

Live enroll saved `right-index-finger`. Gallery is `aay` × 8.

Z-score NCC verifies: 0.3235, 0.6478 (pass), 0.2361, 0.1912, 0.4200,
0.4915 (pass), 0.3035, 0.2315, then 0.5165 (pass) on the first press
during the next `install.sh` (old .so, no `probe_skin=`).

Bright-pixel-mask verifies (new .so, `probe_skin=` present): eleven
presses 0.23–0.38, including three with `probe_skin` 0.99–1.00 and
mean 50–52. Matcher reverted to z-score NCC.

Z-score NCC against the first enrollment, 14 live verifies: one
pass (0.5534), six near-misses 0.43–0.47, rest 0.30–0.39. 1/14 is
below the Windows 3–4/5 bar. The tight enroll quality gate
(mean ≥ 28, skin ≥ 0.55) then made enroll itself too hard. Enroll
is now three fingertip strips in a consecutive sweet band: a new
strip ≥ 0.50 against a stored one is the same height (slide more);
≤ 0.25 against every stored strip jumped a gap (slide less). Each
strip stores all three hold bursts. Verify already takes the best
score against every stored frame. After sweet-band enroll, 23 live
verifies: 11 passed at 0.48, six well-placed presses sat at
0.44–0.47, three bad placements were ≤ 0.33. Threshold was 0.44.
Host journal then logged 156 verifies at 0.44: 64/156 (41%).
Threshold is 0.30. Sweet-band enroll is live-tested on this
chassis. Journal: `verify score=`, `probe_skin=`, `hold_frames=`,
`enroll section=`, `too_similar_at=`, `too_far_at=`.

## Live pad images (this chassis)

Stock libfprint init on this pad returns five 114×57 frames with mean
~246.5 whether empty or held. Windows init (`--wait --init windows`)
gives empty mean ~153 and finger mean ~212, with visible ridges after
`frame - empty` (present mean 59, stddev 17). Overlay `egis0570.h` now
uses that init. Rebuild the overlay `.so` and reinstall before enroll.

## Matcher gate

`EGIS0570_MATCH_THRESHOLD` is 0.30 from the host journal on this
chassis (156 verifies at 0.44 were 64/156 pass; 0.30 is 123/156).
An other-finger corpus from the capture tool (`--label finger` vs
another finger) is still missing.

## Dec 10 2026 quality collapse (Phase 0 forensics)

Host journal `journalctl -u fprintd.service`:

| Era | Pass @ 0.30 | probe_stddev |
| --- | --- | --- |
| Nov 19 – Dec 7 | 59/100 (59%) | ~20, never ≥ 40 |
| Dec 10 – Dec 12 | **0/39** | **~55**, 26/39 ≥ 40 |

Last good: Dec 7 23:22 `score=0.3737`. Overlay still loaded
(`probe_skin=` present), threshold still 0.30, gallery still `aay`×9.
No package/kernel/USB/udev change at the cutover.

Capture forensics 2026-12-12 (`fingerprint/captures-dec/`, re-test
`empty-v2` / `finger-v2` after the operator learned the empty-vs-press
prompts; earlier `empty-dec` was a mixed-up first run and is not the
authority):

| Capture | mean | sd | zeros | sat | vs Oct |
| --- | --- | --- | --- | --- | --- |
| Oct empty | 153.3 | 20.1 | 0 | 0 | baseline |
| Oct finger | 211.5 | 23.9 | 0 | 436 | baseline |
| Dec empty-v2 (pad untouched, 15 frames) | 153.7–154.2 | 19.8–20.1 | **0** | **0** | **healthy, matches Oct** |
| Dec finger-v2 (pressed, 30 frames) | 200.6–205.8 | 39.6–53.6 | **77–228** | **671–1383** | **noisy finger** |
| Dec finger-v2 − empty-v2 MIN/MED | ~54–57 | **27–31** | — | — | degraded (Oct was 17.1) |
| Dec first-run noise MIN (mixed-up empty) | — | **69–70** | 1166 holes | — | journal 60–73 |

Empty pad is healthy and stable when the test is followed. Finger
contact images are degraded vs Oct (zeros + heavy saturation + high
stddev). The empty-pad quality gate passes on `empty-v2` and fails on
a noise stack. The Dec 10+ journal `probe_stddev` 60–73 required a
bad background (noise accepted as empty); Phase 1 rejects that before
matching. Remaining live risk after Phase 1: degraded finger images
may still lower NCC against the Oct 20 gallery.

## Phase 1–2 live results (2026-12-12, after median hold + 5-strip enroll)

Host journal after the 5-strip gallery (`aay` × 15), threshold 0.30:

| Window | pass | fail | rate | mean score |
| --- | --- | --- | --- | --- |
| 03:42 re-enroll (3-strip era, mid) | 14 | 11 | 56% | 0.406 |
| **04:02 5-strip enroll onward** | **9** | **0** | **100%** | **0.536** |

Verify scores in the 100% window: 0.4181–0.5901. `probe_stddev`
19–27 (was 60–73 before Phase 1). `empty_pad=1` on every background.

Enroll sections (5-strip, TOO_FAR 0.15): stored at similarities
0.35, 0.33, 0.48, 0.45 (section 1 is FIRST). Neighbor retries at
0.52–0.66 correctly asked to slide toward nail/joint.

Placement lesson: three strips left tip presses at 0.17–0.24 with
`probe_skin` 0.98 (height mismatch, not contact). Five strips
tip → joint fixed that. Windows quality bar is 3–4/5; this session
is 9/9.
