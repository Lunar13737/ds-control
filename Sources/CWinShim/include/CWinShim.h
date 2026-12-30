// The Windows calls the WinSDK module does not give to Swift. One function per call
// into the system, no logic; it is tested through the PAL interfaces that use it.
#ifndef CWINSHIM_H
#define CWINSHIM_H

#include <stdint.h>
#include <wchar.h>
#include "CWinDesktop.h"
#include "CWinApps.h"
#include "CWinAudio.h"
#include "CWinInputPin.h"
#include "CWinPeer.h"
#include "CWinUSBIP.h"
#include "CWinFirewall.h"
#include "CWinDoubao.h"
#include "CWinHID.h"
#include "CWinKeys.h"
#include "CWinPanels.h"
#include "CWinLanguage.h"
#include "CWinTree.h"
#include "CWinCrash.h"
#include "CWinSpeech.h"
#include "CWinMedia.h"
#include "CWinFetch.h"

/// Puts the calling thread in an MMCSS task ("Games", "Pro Audio"; avrt.h `AvSetMmThreadCharacteristicsW`).
/// Call on the thread itself. Returns a handle for `ds5_mmcss_leave`, or NULL with `*error` set to `GetLastError()`.
void *ds5_mmcss_join(const wchar_t *task, uint32_t *error);

/// Takes the calling thread out of its MMCSS task. Call on the thread that joined. 0 on failure.
int ds5_mmcss_leave(void *handle);

#endif
