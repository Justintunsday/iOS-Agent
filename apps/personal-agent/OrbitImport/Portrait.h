#pragma once
#include <stdint.h>
#include <stddef.h>

// Local little-endian projection interchange only. No resources or executable scene graph.
int tutu_project(const uint8_t *input, size_t length, uint8_t *rgba, size_t capacity);
