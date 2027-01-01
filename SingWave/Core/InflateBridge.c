#include "SingWave-Bridging-Header.h"
#include <stdlib.h>
#include <string.h>
#include <zlib.h>

uint8_t *sw_zlib_inflate(const uint8_t *input, size_t inputLen, size_t *outLen) {
    *outLen = 0;
    if (input == NULL || inputLen == 0) return NULL;

    // Try zlib wrapper first, then raw deflate as fallback.
    for (int pass = 0; pass < 2; pass++) {
        z_stream strm;
        memset(&strm, 0, sizeof(strm));
        if (inflateInit2(&strm, pass == 0 ? 15 : -15) != Z_OK) continue;

        size_t capacity = inputLen * 6 + 65536;
        uint8_t *buffer = (uint8_t *)malloc(capacity);
        if (!buffer) {
            inflateEnd(&strm);
            return NULL;
        }

        strm.next_in = (Bytef *)input;
        strm.avail_in = (uInt)inputLen;
        strm.next_out = buffer;
        strm.avail_out = (uInt)capacity;

        int ret = Z_OK;
        while (ret == Z_OK || ret == Z_BUF_ERROR) {
            ret = inflate(&strm, Z_NO_FLUSH);
            if (ret == Z_STREAM_END) break;
            if (ret == Z_BUF_ERROR) {
                // Output buffer full; grow it.
                if (strm.avail_out == 0) {
                    size_t newCap = capacity * 2;
                    uint8_t *nb = (uint8_t *)realloc(buffer, newCap);
                    if (!nb) break;
                    buffer = nb;
                    strm.next_out = buffer + capacity;
                    strm.avail_out = (uInt)(newCap - capacity);
                    capacity = newCap;
                    continue;
                } else {
                    break;
                }
            }
            if (strm.avail_out == 0 && ret == Z_OK) {
                size_t newCap = capacity * 2;
                uint8_t *nb = (uint8_t *)realloc(buffer, newCap);
                if (!nb) break;
                buffer = nb;
                strm.next_out = buffer + capacity;
                strm.avail_out = (uInt)(newCap - capacity);
                capacity = newCap;
            } else if (ret != Z_OK) {
                break;
            }
        }

        size_t produced = (size_t)strm.total_out;
        inflateEnd(&strm);

        if (produced > 0) {
            *outLen = produced;
            return buffer;
        }
        free(buffer);
    }
    return NULL;
}

void sw_free_buffer(uint8_t *ptr) {
    free(ptr);
}
