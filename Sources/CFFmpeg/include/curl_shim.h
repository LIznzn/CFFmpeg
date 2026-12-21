#ifndef CURL_SHIM_H
#define CURL_SHIM_H

#include <stddef.h>
#include <stdint.h>
#include <curl/curl.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef enum SPCurlTransferKind {
    SPCurlTransferKindGet = 0,
    SPCurlTransferKindList = 1,
    SPCurlTransferKindSize = 2,
} SPCurlTransferKind;

typedef struct SPCurlResponse {
    int resultCode;
    long responseCode;
    long long contentLength;
    uint8_t *data;
    size_t dataLength;
    char *errorMessage;
} SPCurlResponse;

typedef struct SPCurlStreamResponse {
    int resultCode;
    long responseCode;
    long long contentLength;
    long long downloadedLength;
    int wasCancelled;
    char *errorMessage;
} SPCurlStreamResponse;

typedef struct SPCurlSession SPCurlSession;
typedef int (*SPCurlDataCallback)(const uint8_t *data, size_t dataLength, void *userdata);
typedef int (*SPCurlCancelCallback)(void *userdata);

int sp_curl_global_init(void);

// Swift does not import CURLVERSION_NOW (a macro alias to a C enum).
static inline const curl_version_info_data *sp_curl_version_info(void) {
    return curl_version_info(CURLVERSION_NOW);
}

SPCurlSession *sp_curl_session_create(void);
void sp_curl_session_free(SPCurlSession *session);

SPCurlResponse sp_curl_perform(
    const char *url,
    const char *username,
    const char *password,
    SPCurlTransferKind kind,
    const char *customRequest,
    long long offset,
    long long length,
    long timeoutSeconds,
    int useSSL,
    int verifyTLS
);

SPCurlResponse sp_curl_session_perform(
    SPCurlSession *session,
    const char *url,
    const char *username,
    const char *password,
    SPCurlTransferKind kind,
    const char *customRequest,
    long long offset,
    long long length,
    long timeoutSeconds,
    int useSSL,
    int verifyTLS
);

SPCurlStreamResponse sp_curl_session_stream(
    SPCurlSession *session,
    const char *url,
    const char *username,
    const char *password,
    long long offset,
    long timeoutSeconds,
    int useSSL,
    int verifyTLS,
    SPCurlDataCallback dataCallback,
    SPCurlCancelCallback cancelCallback,
    void *userdata
);

void sp_curl_response_free(SPCurlResponse *response);
void sp_curl_stream_response_free(SPCurlStreamResponse *response);

#ifdef __cplusplus
}
#endif

#endif /* CURL_SHIM_H */
