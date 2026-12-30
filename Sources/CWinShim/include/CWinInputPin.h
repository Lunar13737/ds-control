#ifndef CWININPUTPIN_H
#define CWININPUTPIN_H

#include <stdint.h>

// The system's default recording device (the microphone lock, PAL's DefaultInputPin). Each call does its own COM
// work on the calling thread (any apartment) and may take a while: not on the interface thread.

/// Once for each active recording device: its endpoint id and its name as Sound settings shows it.
typedef void (*ds5_input_each)(void *context, const uint16_t *id, const uint16_t *name);
/// 0, or an HRESULT.
int32_t ds5_inputs(ds5_input_each each, void *context);
/// The same for each active playback device.
int32_t ds5_outputs(ds5_input_each each, void *context);
/// Once for each program that records from an active recording device now: the device's endpoint id and the program's
/// process id. No sound is read for it. 0, or an HRESULT.
typedef void (*ds5_input_use)(void *context, const uint16_t *id, uint32_t process);
int32_t ds5_input_uses(ds5_input_use each, void *context);
/// The default recording device's endpoint id into `id` (`capacity` characters with the end); 0, or an HRESULT
/// (E_NOTFOUND: none).
int32_t ds5_input_default(uint16_t *id, uint32_t capacity);
/// Makes `id` the default recording device, as "Set Default" in Sound settings does; the default communications
/// device (calls) is left as the user set it. 0, or an HRESULT.
int32_t ds5_input_set(const uint16_t *id);

/// Calls `changed` (on a system thread) when a device comes, goes or becomes the default. One watch per program;
/// it stays until the program ends. 0, or an HRESULT.
typedef void (*ds5_input_changed)(void *context);
int32_t ds5_input_watch(ds5_input_changed changed, void *context);

#endif
