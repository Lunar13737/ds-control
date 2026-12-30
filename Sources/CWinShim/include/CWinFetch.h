// What a newer version of DS Control needs of Windows (UpdateFlow, DSAudio): loading a file, and the signature's arithmetic.
#ifndef DS5_CWIN_FETCH_H
#define DS5_CWIN_FETCH_H

#include <stdint.h>

/// So far, of how much (0: not known); 0 stops it.
typedef int (*ds5_fetch_progress)(void *context, int64_t done, int64_t all);
/// Loads an https address into a file and waits for it: by the system's proxy, without cookies, saying nothing about this computer, and
/// never on to an address without encryption. 0, or the error (an HTTP status is 1 to 999).
uint32_t ds5_fetch(const unsigned short *address, const unsigned short *file, ds5_fetch_progress progress, void *context);
/// ECDSA on P-256 over the SHA-256 of `data`: `signature` is r and s, `key` x and y, 64 bytes each. 1 when it is right.
int ds5_signed(const uint8_t *data, uint32_t length, const uint8_t *signature, const uint8_t *key);

#endif
