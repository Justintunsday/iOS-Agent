#pragma once
#include <stdint.h>
#include <stddef.h>

// Local little-endian projection interchange only. No resources or executable scene graph.
int tutu_project(const uint8_t *input, size_t length, uint8_t *rgba, size_t capacity);

// TUTUM02, 256 x 256 RGBA. Zero seconds is the static pose.
// activity: 0 resting, 1 submitting, 2 processing. tap_age is negative when absent.
int tutu_frame(const uint8_t *input, size_t length, uint8_t *rgba, size_t capacity,
               double seconds, int activity, double tap_age);
