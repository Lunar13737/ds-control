// See include/CWinFetch.h.
#include <windows.h>
#include <winhttp.h>
#include <bcrypt.h>
#include <string.h>
#include "CWinFetch.h"

#define PIECE 65536

uint32_t ds5_fetch(const unsigned short *address, const unsigned short *file, ds5_fetch_progress progress, void *context) {
    HINTERNET session = NULL, connection = NULL, request = NULL;
    HANDLE out = INVALID_HANDLE_VALUE;
    uint8_t *piece = NULL;
    uint32_t error = ERROR_SUCCESS;
    wchar_t host[256], path[4096];
    URL_COMPONENTS parts = { .dwStructSize = sizeof parts, .lpszHostName = host, .dwHostNameLength = 256, .lpszUrlPath = path, .dwUrlPathLength = 4096 };
    if (!WinHttpCrackUrl((LPCWSTR)address, 0, 0, &parts)) return GetLastError();
    if (parts.nScheme != INTERNET_SCHEME_HTTPS) return ERROR_WINHTTP_UNRECOGNIZED_SCHEME;

#define TRY(call) if (!(call)) { error = GetLastError(); if (!error) error = ERROR_GEN_FAILURE; goto done; }
    TRY(session = WinHttpOpen(L"DS-Control", WINHTTP_ACCESS_TYPE_AUTOMATIC_PROXY, WINHTTP_NO_PROXY_NAME, WINHTTP_NO_PROXY_BYPASS, 0));
    TRY(WinHttpSetTimeouts(session, 30000, 30000, 30000, 30000));
    TRY(connection = WinHttpConnect(session, host, parts.nPort, 0));
    TRY(request = WinHttpOpenRequest(connection, L"GET", path, NULL, WINHTTP_NO_REFERER, WINHTTP_DEFAULT_ACCEPT_TYPES, WINHTTP_FLAG_SECURE));
    DWORD redirects = WINHTTP_OPTION_REDIRECT_POLICY_DISALLOW_HTTPS_TO_HTTP, off = WINHTTP_DISABLE_COOKIES;
    TRY(WinHttpSetOption(request, WINHTTP_OPTION_REDIRECT_POLICY, &redirects, sizeof redirects));
    TRY(WinHttpSetOption(request, WINHTTP_OPTION_DISABLE_FEATURE, &off, sizeof off));
    TRY(WinHttpSendRequest(request, WINHTTP_NO_ADDITIONAL_HEADERS, 0, WINHTTP_NO_REQUEST_DATA, 0, 0, 0));
    TRY(WinHttpReceiveResponse(request, NULL));

    DWORD status = 0, size = sizeof status;
    TRY(WinHttpQueryHeaders(request, WINHTTP_QUERY_STATUS_CODE | WINHTTP_QUERY_FLAG_NUMBER, WINHTTP_HEADER_NAME_BY_INDEX, &status, &size, WINHTTP_NO_HEADER_INDEX));
    if (status != 200) { error = status ? status : ERROR_GEN_FAILURE; goto done; }
    DWORD length = 0;
    size = sizeof length;
    if (!WinHttpQueryHeaders(request, WINHTTP_QUERY_CONTENT_LENGTH | WINHTTP_QUERY_FLAG_NUMBER, WINHTTP_HEADER_NAME_BY_INDEX, &length, &size, WINHTTP_NO_HEADER_INDEX)) length = 0;

    TRY(piece = HeapAlloc(GetProcessHeap(), 0, PIECE));
    out = CreateFileW((LPCWSTR)file, GENERIC_WRITE, 0, NULL, CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, NULL);
    TRY(out != INVALID_HANDLE_VALUE);
    int64_t got = 0;
    for (;;) {
        DWORD read = 0, written = 0;
        TRY(WinHttpReadData(request, piece, PIECE, &read));
        if (!read) break;
        TRY(WriteFile(out, piece, read, &written, NULL) && written == read);
        got += read;
        if (!progress(context, got, length)) { error = ERROR_CANCELLED; goto done; }
    }
    if (length && got != length) error = ERROR_HANDLE_EOF;
#undef TRY
done:
    if (out != INVALID_HANDLE_VALUE) { CloseHandle(out); if (error) DeleteFileW((LPCWSTR)file); }
    if (piece) HeapFree(GetProcessHeap(), 0, piece);
    if (request) WinHttpCloseHandle(request);
    if (connection) WinHttpCloseHandle(connection);
    if (session) WinHttpCloseHandle(session);
    return error;
}

int ds5_signed(const uint8_t *data, uint32_t length, const uint8_t *signature, const uint8_t *key) {
    struct { BCRYPT_ECCKEY_BLOB head; uint8_t point[64]; } blob = { .head = { BCRYPT_ECDSA_PUBLIC_P256_MAGIC, 32 } };
    uint8_t digest[32];
    BCRYPT_KEY_HANDLE handle = NULL;
    memcpy(blob.point, key, sizeof blob.point);
    if (BCryptHash(BCRYPT_SHA256_ALG_HANDLE, NULL, 0, (PUCHAR)data, length, digest, sizeof digest) < 0) return 0;
    if (BCryptImportKeyPair(BCRYPT_ECDSA_P256_ALG_HANDLE, NULL, BCRYPT_ECCPUBLIC_BLOB, &handle, (PUCHAR)&blob, sizeof blob, 0) < 0) return 0;
    int right = BCryptVerifySignature(handle, NULL, digest, sizeof digest, (PUCHAR)signature, 64, 0) == 0;
    BCryptDestroyKey(handle);
    return right;
}
