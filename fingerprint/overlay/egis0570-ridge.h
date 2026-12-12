/*
 * Clean-room ridge matcher for EgisTec 0570 114x57 frames.
 * Contrast-normalize plus NCC. LGPL-2.1-or-later. No vendor coefficients.
 */

#ifndef EGIS0570_RIDGE_H
#define EGIS0570_RIDGE_H 1

#include <stdint.h>

double egis0570_ridge_frame_mean (const uint8_t *frame_bytes,
                                  int pixel_count);

double egis0570_ridge_frame_stddev (const uint8_t *frame_bytes,
                                    int pixel_count,
                                    double mean_value);

/* Count pixels at or below the quiet threshold / at or above the bright one. */
void egis0570_ridge_frame_pixel_counts (const uint8_t *frame_bytes,
                                        int pixel_count,
                                        int quiet_threshold,
                                        int bright_threshold,
                                        int *out_quiet_count,
                                        int *out_bright_count);

/*
 * Per-pixel temporal median of stack_count frames. Used for the
 * empty-pad background so one glitched frame cannot punch holes
 * (the Dec 10 2026 collapse: MIN-of-noisy-empty → probe_stddev ~70).
 */
void egis0570_ridge_build_background_median (const uint8_t *stack_bytes,
                                             int frame_size_bytes,
                                             int stack_count,
                                             uint8_t *out_background_bytes);

/*
 * Empty-pad quality gate. Healthy Windows-init empty on this chassis
 * is mean ~153, stddev ~20, zeros 0, saturated 0. Rejects finger-on-pad
 * (mean ~212) and noise stacks (high stddev / zeros / holes).
 * Returns 1 when the background is acceptable, 0 otherwise.
 */
int egis0570_ridge_background_is_empty_pad (const uint8_t *background_bytes,
                                            int pixel_count);

void egis0570_ridge_subtract_background (const uint8_t *frame_bytes,
                                         const uint8_t *background_bytes,
                                         uint8_t       *output_bytes,
                                         int            pixel_count);

int egis0570_ridge_finger_present (const uint8_t *frame_bytes,
                                   const uint8_t *background_bytes,
                                   int pixel_count,
                                   double minimum_mean,
                                   double minimum_stddev);

/*
 * Majority finger-present: at least minimum_count of stack_count
 * frames must pass the subtracted mean/stddev gate. One noisy frame
 * no longer trips a hold by itself.
 */
int egis0570_ridge_finger_present_majority (const uint8_t *stack_bytes,
                                            const uint8_t *background_bytes,
                                            int frame_size_bytes,
                                            int stack_count,
                                            int minimum_count,
                                            double minimum_mean,
                                            double minimum_stddev);

double egis0570_ridge_match_score (const uint8_t *probe_bytes,
                                   const uint8_t *gallery_bytes,
                                   int frame_width_pixels,
                                   int frame_height_pixels);

double egis0570_ridge_signal_fraction (const uint8_t *frame_bytes,
                                       int pixel_count);

/*
 * Keep the most plausible frame of a 5-frame burst. Never picks by
 * raw max stddev: a corrupt frame (std 28–73) always beats healthy
 * ridges (~17) and that is what got stored after Dec 10 2026.
 * Prefers the frame whose subtracted stddev is closest to the burst
 * median; rejects outliers beyond a sane band when alternatives exist.
 */
void egis0570_ridge_pick_best_frame (const uint8_t *capture_payload,
                                     const uint8_t *background_bytes,
                                     uint8_t       *best_frame_bytes,
                                     int            frame_size_bytes,
                                     int            frame_count);

#endif
