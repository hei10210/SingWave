#ifndef SingWave_Bridging_Header_h
#define SingWave_Bridging_Header_h

#include <stdint.h>
#include <stddef.h>

uint8_t *sw_zlib_inflate(const uint8_t *input, size_t inputLen, size_t *outLen);
void sw_free_buffer(uint8_t *ptr);

#endif
