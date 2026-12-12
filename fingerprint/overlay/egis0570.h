/*
 * Egis Technology Inc. (aka. LighTuning) 0570 driver for libfprint
 * Press-mode overlay for the Acer Swift SF514-52T (USB 1c7a:0570).
 *
 * Copyright (C) 2021 Maxim Kolesnikov <kolesnikov@svyazcom.ru>
 * Copyright (C) 2021 Saeed/Ali Rk <saeed.ali.rahimi@gmail.com>
 *
 * This library is free software; you can redistribute it and/or
 * modify it under the terms of the GNU Lesser General Public
 * License as published by the Free Software Foundation; either
 * version 2.1 of the License, or (at your option) any later version.
 */

#ifndef __EGIS0570_H
#define __EGIS0570_H 1

#define EGIS0570_CONF 1
#define EGIS0570_INTF 0

#define EGIS0570_EPOUT 0x04
#define EGIS0570_EPIN 0x83

#define EGIS0570_TIMEOUT 10000
#define EGIS0570_PKTSIZE 7

#define EGIS0570_INIT_TOTAL (sizeof ((init_pkts)) / sizeof ((init_pkts[0])))

/*
 * Windows-derived init (tmullender/egis-eh570 demo.c). Stock libfprint
 * packets on this pad returned near-white frames with no empty-vs-finger
 * contrast. Confirmed on SF514-52T bcdDevice 1041: empty mean ~153,
 * finger mean ~212, ridges visible after frame minus empty background.
 */
static unsigned char init_pkts[][EGIS0570_PKTSIZE] =
{
  { 0x45, 0x47, 0x49, 0x53, 0x01, 0x0d, 0x00 },
  { 0x45, 0x47, 0x49, 0x53, 0x01, 0x0e, 0x00 },
  { 0x45, 0x47, 0x49, 0x53, 0x01, 0x02, 0x1f },
  { 0x45, 0x47, 0x49, 0x53, 0x01, 0x05, 0x08 },
  { 0x45, 0x47, 0x49, 0x53, 0x01, 0x03, 0xff },
  { 0x45, 0x47, 0x49, 0x53, 0x01, 0x10, 0x00 },
  { 0x45, 0x47, 0x49, 0x53, 0x01, 0x11, 0x38 },
  { 0x45, 0x47, 0x49, 0x53, 0x01, 0x12, 0x00 },
  { 0x45, 0x47, 0x49, 0x53, 0x01, 0x13, 0x71 },
  { 0x45, 0x47, 0x49, 0x53, 0x01, 0x20, 0x41 },
  { 0x45, 0x47, 0x49, 0x53, 0x01, 0x58, 0x41 },
  { 0x45, 0x47, 0x49, 0x53, 0x01, 0x21, 0x09 },
  { 0x45, 0x47, 0x49, 0x53, 0x01, 0x57, 0x09 },
  { 0x45, 0x47, 0x49, 0x53, 0x01, 0x22, 0x02 },
  { 0x45, 0x47, 0x49, 0x53, 0x01, 0x56, 0x02 },
  { 0x45, 0x47, 0x49, 0x53, 0x01, 0x23, 0x01 },
  { 0x45, 0x47, 0x49, 0x53, 0x01, 0x55, 0x01 },
  { 0x45, 0x47, 0x49, 0x53, 0x01, 0x24, 0x00 },
  { 0x45, 0x47, 0x49, 0x53, 0x01, 0x54, 0x00 },
  { 0x45, 0x47, 0x49, 0x53, 0x01, 0x25, 0x00 },
  { 0x45, 0x47, 0x49, 0x53, 0x01, 0x53, 0x00 },
  { 0x45, 0x47, 0x49, 0x53, 0x01, 0x15, 0x00 },
  { 0x45, 0x47, 0x49, 0x53, 0x01, 0x16, 0x41 },
  { 0x45, 0x47, 0x49, 0x53, 0x01, 0x09, 0x0a },
  { 0x45, 0x47, 0x49, 0x53, 0x01, 0x14, 0x00 },
  { 0x45, 0x47, 0x49, 0x53, 0x01, 0x02, 0x0f },
  { 0x45, 0x47, 0x49, 0x53, 0x01, 0x03, 0x80 },
  { 0x45, 0x47, 0x49, 0x53, 0x00, 0x02, 0x80 },
  { 0x45, 0x47, 0x49, 0x53, 0x01, 0x02, 0x2f },
  { 0x45, 0x47, 0x49, 0x53, 0x06, 0x00, 0xfe },
};

#define EGIS0570_INPSIZE 32512
#define EGIS0570_IMGSIZE 6498
#define EGIS0570_IMGWIDTH 114
#define EGIS0570_IMGHEIGHT 57
#define EGIS0570_IMGCOUNT 5

#define EGIS0570_REPEAT_TOTAL (sizeof ((repeat_pkts)) / sizeof ((repeat_pkts[0])))

static unsigned char repeat_pkts[][EGIS0570_PKTSIZE] =
{
  { 0x45, 0x47, 0x49, 0x53, 0x01, 0x02, 0x0f },
  { 0x45, 0x47, 0x49, 0x53, 0x00, 0x02, 0x0f },
  { 0x45, 0x47, 0x49, 0x53, 0x01, 0x02, 0x2f },
  { 0x45, 0x47, 0x49, 0x53, 0x06, 0x00, 0xfe },
};

/* Finger present after background subtract. */
#define EGIS0570_MIN_MEAN 18.0
#define EGIS0570_MIN_STDDEV 7.0
#define EGIS0570_HOLD_BURSTS 3

/*
 * User-visible enroll presses along the fingertip (nail → joint).
 * The pad is landscape 114×57; a finger sits portrait, so each press
 * is one horizontal strip. Three strips left tip presses outside the
 * gallery band (Dec 12 2026: full-coverage misses at 0.17–0.24 with
 * probe_skin 0.98). Five neighbour strips span more of the pad.
 * Verify matches the live press against any stored strip.
 */
#define EGIS0570_ENROLL_STAGES 5

/*
 * Sweet band for enroll strips 2 and 3. Score is the best z-score
 * NCC against already stored strips (same matcher as verify).
 *
 *   >= EGIS0570_ENROLL_TOO_SIMILAR  same height → slide more
 *   in (TOO_FAR, TOO_SIMILAR)       neighbour overlap → store
 *   <= EGIS0570_ENROLL_TOO_FAR      jumped a gap → slide less
 *
 * Same-finger re-presses on this pad historically clustered around
 * 0.43–0.55. Live login misses in a gap were 0.23–0.28; TOO_FAR sat
 * on that cliff. Dec 12 2026 degraded finger images (zeros/sat,
 * raw probe_stddev 40–54) depressed neighbor NCC to 0.09–0.24, so
 * 0.25 rejected every strip 2 attempt. Floor is 0.15 to let current
 * neighbors store; verify MATCH_THRESHOLD stays 0.30. Do not stitch
 * strips to cover a gap; photograph the skin at enroll instead.
 */
#define EGIS0570_ENROLL_TOO_SIMILAR 0.50
#define EGIS0570_ENROLL_TOO_FAR 0.15

/*
 * Clean-room ridge matcher accept point. Host journal on this
 * chassis (156 verifies, sweet-band gallery aay×9, 2026-10-20
 * through 2026-11-19): 64/156 (41%) passed at 0.44. Full-coverage
 * presses (probe_skin ≥ 0.90, mean ≥ 35) were 60/113 (53%) at
 * 0.44 and 102/113 (90%) at 0.30. 0.30 is the login gate so
 * well-placed presses in 0.30–0.43 unlock. Full-coverage misses
 * remaining at 0.30 sit at 0.26–0.29. There is no other-finger
 * FAR corpus.
 */
#define EGIS0570_MATCH_THRESHOLD 0.30

#endif
