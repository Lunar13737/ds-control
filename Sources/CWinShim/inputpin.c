// See include/CWinInputPin.h.
#define COBJMACROS
#include <windows.h>
#include <initguid.h>
#include <mmdeviceapi.h>
#include <audiopolicy.h>
#include <functiondiscoverykeys_devpkey.h>
#include "CWinInputPin.h"

DEFINE_GUID(pin_enumerator_class, 0xBCDE0395, 0xE52F, 0x467C, 0x8E, 0x3D, 0xC4, 0x57, 0x92, 0x91, 0x69, 0x2E);
DEFINE_GUID(pin_enumerator, 0xA95664D2, 0x9614, 0x4F35, 0xA7, 0x46, 0xDE, 0x8D, 0xB6, 0x36, 0x17, 0xE6);
DEFINE_GUID(pin_notify, 0x7991EEC9, 0x7E89, 0x4D85, 0x83, 0x90, 0x6C, 0x70, 0x3C, 0xEC, 0x60, 0xC0);
DEFINE_GUID(pin_sessions, 0x77AA99A0, 0x1BD6, 0x484F, 0x8B, 0xC7, 0x2C, 0x65, 0x4C, 0x9A, 0x9B, 0x6F);
DEFINE_GUID(pin_session, 0xBFB7FF88, 0x7239, 0x4FC9, 0x8F, 0xA2, 0x07, 0xC9, 0x50, 0xBE, 0x9C, 0x6D);
// Not in the SDK: the interface Sound settings itself uses to set the default device (used by every tool that does).
DEFINE_GUID(policy_class, 0x870AF99C, 0x171D, 0x4F9E, 0xAF, 0x0D, 0xE6, 0x3D, 0xF4, 0x0C, 0x2B, 0xC9);
DEFINE_GUID(policy_config, 0xF8679F50, 0x850A, 0x41CF, 0x9C, 0x72, 0x43, 0x0F, 0x29, 0x02, 0x90, 0xC8);

typedef struct policy policy;
typedef struct {
    HRESULT (STDMETHODCALLTYPE *QueryInterface)(policy *, REFIID, void **);
    ULONG (STDMETHODCALLTYPE *AddRef)(policy *);
    ULONG (STDMETHODCALLTYPE *Release)(policy *);
    void *GetMixFormat, *GetDeviceFormat, *ResetDeviceFormat, *SetDeviceFormat, *GetProcessingPeriod,
         *SetProcessingPeriod, *GetShareMode, *SetShareMode, *GetPropertyValue, *SetPropertyValue;
    HRESULT (STDMETHODCALLTYPE *SetDefaultEndpoint)(policy *, LPCWSTR, ERole);
    void *SetEndpointVisibility;
} policy_table;
struct policy { const policy_table *table; };

#define E_NOTFOUND_ ((HRESULT)0x80070490)

/// COM for the call, in whatever apartment the thread already has.
static int enter(void) { HRESULT r = CoInitializeEx(NULL, COINIT_MULTITHREADED); return SUCCEEDED(r); }
static void leave(int entered) { if (entered) CoUninitialize(); }

static HRESULT enumerator(IMMDeviceEnumerator **all) {
    return CoCreateInstance(&pin_enumerator_class, NULL, CLSCTX_ALL, &pin_enumerator, (void **)all);
}

static int32_t each_device(EDataFlow flow, ds5_input_each each, void *context) {
    int entered = enter();
    IMMDeviceEnumerator *all = NULL;
    IMMDeviceCollection *list = NULL;
    UINT count = 0;
    HRESULT result = enumerator(&all);
    if (SUCCEEDED(result)) result = IMMDeviceEnumerator_EnumAudioEndpoints(all, flow, DEVICE_STATE_ACTIVE, &list);
    if (SUCCEEDED(result)) IMMDeviceCollection_GetCount(list, &count);
    for (UINT i = 0; SUCCEEDED(result) && i < count; i++) {
        IMMDevice *device = NULL;
        IPropertyStore *store = NULL;
        LPWSTR id = NULL;
        PROPVARIANT name;
        PropVariantInit(&name);
        if (SUCCEEDED(IMMDeviceCollection_Item(list, i, &device)) && SUCCEEDED(IMMDevice_GetId(device, &id))) {
            if (SUCCEEDED(IMMDevice_OpenPropertyStore(device, STGM_READ, &store)))
                IPropertyStore_GetValue(store, &PKEY_Device_FriendlyName, &name);
            each(context, (const uint16_t *)id, (const uint16_t *)(name.vt == VT_LPWSTR ? name.pwszVal : id));
        }
        PropVariantClear(&name);
        if (id) CoTaskMemFree(id);
        if (store) IPropertyStore_Release(store);
        if (device) IMMDevice_Release(device);
    }
    if (list) IMMDeviceCollection_Release(list);
    if (all) IMMDeviceEnumerator_Release(all);
    leave(entered);
    return result;
}

int32_t ds5_inputs(ds5_input_each each, void *context) { return each_device(eCapture, each, context); }
int32_t ds5_outputs(ds5_input_each each, void *context) { return each_device(eRender, each, context); }

/// The programs whose stream from this device runs.
static void each_use(IMMDevice *device, LPCWSTR id, ds5_input_use each, void *context) {
    IAudioSessionManager2 *manager = NULL;
    IAudioSessionEnumerator *sessions = NULL;
    int count = 0;
    if (SUCCEEDED(IMMDevice_Activate(device, &pin_sessions, CLSCTX_ALL, NULL, (void **)&manager))
        && SUCCEEDED(IAudioSessionManager2_GetSessionEnumerator(manager, &sessions)))
        IAudioSessionEnumerator_GetCount(sessions, &count);
    for (int i = 0; i < count; i++) {
        IAudioSessionControl *session = NULL;
        IAudioSessionControl2 *more = NULL;
        AudioSessionState state = AudioSessionStateInactive;
        DWORD process = 0;
        if (SUCCEEDED(IAudioSessionEnumerator_GetSession(sessions, i, &session))
            && SUCCEEDED(IAudioSessionControl_GetState(session, &state)) && state == AudioSessionStateActive
            && SUCCEEDED(IAudioSessionControl_QueryInterface(session, &pin_session, (void **)&more))
            && SUCCEEDED(IAudioSessionControl2_GetProcessId(more, &process)) && process != 0)
            each(context, (const uint16_t *)id, process);
        if (more) IAudioSessionControl2_Release(more);
        if (session) IAudioSessionControl_Release(session);
    }
    if (sessions) IAudioSessionEnumerator_Release(sessions);
    if (manager) IAudioSessionManager2_Release(manager);
}

int32_t ds5_input_uses(ds5_input_use each, void *context) {
    int entered = enter();
    IMMDeviceEnumerator *all = NULL;
    IMMDeviceCollection *list = NULL;
    UINT count = 0;
    HRESULT result = enumerator(&all);
    if (SUCCEEDED(result)) result = IMMDeviceEnumerator_EnumAudioEndpoints(all, eCapture, DEVICE_STATE_ACTIVE, &list);
    if (SUCCEEDED(result)) IMMDeviceCollection_GetCount(list, &count);
    for (UINT i = 0; SUCCEEDED(result) && i < count; i++) {
        IMMDevice *device = NULL;
        LPWSTR id = NULL;
        if (SUCCEEDED(IMMDeviceCollection_Item(list, i, &device)) && SUCCEEDED(IMMDevice_GetId(device, &id)))
            each_use(device, id, each, context);
        if (id) CoTaskMemFree(id);
        if (device) IMMDevice_Release(device);
    }
    if (list) IMMDeviceCollection_Release(list);
    if (all) IMMDeviceEnumerator_Release(all);
    leave(entered);
    return result;
}

int32_t ds5_input_default(uint16_t *id, uint32_t capacity) {
    int entered = enter();
    IMMDeviceEnumerator *all = NULL;
    IMMDevice *device = NULL;
    LPWSTR found = NULL;
    HRESULT result = enumerator(&all);
    if (SUCCEEDED(result)) result = IMMDeviceEnumerator_GetDefaultAudioEndpoint(all, eCapture, eConsole, &device);
    if (SUCCEEDED(result)) result = IMMDevice_GetId(device, &found);
    if (SUCCEEDED(result)) {
        if (wcslen(found) < capacity) wcscpy_s((wchar_t *)id, capacity, found);
        else result = HRESULT_FROM_WIN32(ERROR_INSUFFICIENT_BUFFER);
        CoTaskMemFree(found);
    }
    if (device) IMMDevice_Release(device);
    if (all) IMMDeviceEnumerator_Release(all);
    leave(entered);
    return result;
}

int32_t ds5_input_set(const uint16_t *id) {
    int entered = enter();
    policy *config = NULL;
    HRESULT result = CoCreateInstance(&policy_class, NULL, CLSCTX_ALL, &policy_config, (void **)&config);
    for (ERole role = eConsole; SUCCEEDED(result) && role <= eMultimedia; role++)
        result = config->table->SetDefaultEndpoint(config, (LPCWSTR)id, role);
    if (config) config->table->Release(config);
    leave(entered);
    return result;
}

// MARK: watching

typedef struct { IMMNotificationClientVtbl *table; ds5_input_changed changed; void *context; } watcher;

static HRESULT STDMETHODCALLTYPE w_query(IMMNotificationClient *self, REFIID iid, void **out) {
    if (IsEqualIID(iid, &IID_IUnknown) || IsEqualIID(iid, &pin_notify)) { *out = self; return S_OK; }
    *out = NULL; return E_NOINTERFACE;
}
static ULONG STDMETHODCALLTYPE w_ref(IMMNotificationClient *self) { (void)self; return 1; }
static void tell(IMMNotificationClient *self) { watcher *w = (watcher *)self; w->changed(w->context); }
static HRESULT STDMETHODCALLTYPE w_state(IMMNotificationClient *self, LPCWSTR id, DWORD state) { (void)id; (void)state; tell(self); return S_OK; }
static HRESULT STDMETHODCALLTYPE w_added(IMMNotificationClient *self, LPCWSTR id) { (void)id; tell(self); return S_OK; }
static HRESULT STDMETHODCALLTYPE w_removed(IMMNotificationClient *self, LPCWSTR id) { (void)id; tell(self); return S_OK; }
static HRESULT STDMETHODCALLTYPE w_default(IMMNotificationClient *self, EDataFlow flow, ERole role, LPCWSTR id) {
    (void)id;
    if (flow == eCapture && role == eConsole) tell(self);
    return S_OK;
}
static HRESULT STDMETHODCALLTYPE w_property(IMMNotificationClient *self, LPCWSTR id, const PROPERTYKEY key) { (void)self; (void)id; (void)key; return S_OK; }

static IMMNotificationClientVtbl watcher_table = { w_query, w_ref, w_ref, w_state, w_added, w_removed, w_default, w_property };
static watcher the_watcher;
static IMMDeviceEnumerator *watching;

int32_t ds5_input_watch(ds5_input_changed changed, void *context) {
    if (watching) return HRESULT_FROM_WIN32(ERROR_ALREADY_EXISTS);
    int entered = enter();
    the_watcher.table = &watcher_table; the_watcher.changed = changed; the_watcher.context = context;
    HRESULT result = enumerator(&watching);
    if (SUCCEEDED(result)) result = IMMDeviceEnumerator_RegisterEndpointNotificationCallback(watching, (IMMNotificationClient *)&the_watcher);
    if (FAILED(result) && watching) { IMMDeviceEnumerator_Release(watching); watching = NULL; }
    // The enumerator stays: dropping it ends the watch. COM stays entered on this thread for the same reason.
    (void)entered;
    return result;
}
