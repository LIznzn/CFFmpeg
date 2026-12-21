#include "curl_shim.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

typedef struct SPCurlBuffer {
    uint8_t *data;
    size_t size;
    size_t capacity;
} SPCurlBuffer;

static char *sp_curl_strdup(const char *text) {
    if (text == NULL) {
        return NULL;
    }

    size_t length = strlen(text);
    char *copy = (char *)malloc(length + 1);
    if (copy == NULL) {
        return NULL;
    }
    memcpy(copy, text, length + 1);
    return copy;
}

static size_t sp_curl_write_callback(char *ptr, size_t size, size_t nmemb, void *userdata) {
    if (size && nmemb > SIZE_MAX / size) return 0;
    size_t byteCount = size * nmemb;
    SPCurlBuffer *buffer = (SPCurlBuffer *)userdata;
    if (byteCount == 0) {
        return 0;
    }

    if (byteCount > SIZE_MAX - buffer->size) return 0;
    if (buffer->size + byteCount > buffer->capacity) {
        size_t nextCapacity = buffer->capacity == 0 ? 65536 : buffer->capacity;
        while (nextCapacity < buffer->size + byteCount) {
            if (nextCapacity > SIZE_MAX / 2) return 0;
            nextCapacity *= 2;
        }

        uint8_t *nextData = (uint8_t *)realloc(buffer->data, nextCapacity);
        if (nextData == NULL) {
            return 0;
        }
        buffer->data = nextData;
        buffer->capacity = nextCapacity;
    }

    memcpy(buffer->data + buffer->size, ptr, byteCount);
    buffer->size += byteCount;
    return byteCount;
}

int sp_curl_global_init(void) {
    return (int)curl_global_init(CURL_GLOBAL_DEFAULT);
}

struct SPCurlSession {
    CURL *curl;
};

typedef struct SPCurlStreamContext {
    SPCurlDataCallback dataCallback;
    SPCurlCancelCallback cancelCallback;
    void *userdata;
    long long downloadedLength;
    int wasCancelled;
} SPCurlStreamContext;

static size_t sp_curl_stream_write_callback(char *ptr, size_t size, size_t nmemb, void *userdata) {
    size_t byteCount = size * nmemb;
    SPCurlStreamContext *context = (SPCurlStreamContext *)userdata;
    if (byteCount == 0) {
        return 0;
    }
    if (context == NULL) {
        return 0;
    }
    if (context->cancelCallback != NULL && context->cancelCallback(context->userdata)) {
        context->wasCancelled = 1;
        return 0;
    }
    if (context->dataCallback != NULL && !context->dataCallback((const uint8_t *)ptr, byteCount, context->userdata)) {
        context->wasCancelled = 1;
        return 0;
    }
    context->downloadedLength += (long long)byteCount;
    return byteCount;
}

static int sp_curl_stream_progress_callback(
    void *userdata,
    curl_off_t downloadTotal,
    curl_off_t downloadNow,
    curl_off_t uploadTotal,
    curl_off_t uploadNow
) {
    (void)downloadTotal;
    (void)downloadNow;
    (void)uploadTotal;
    (void)uploadNow;

    SPCurlStreamContext *context = (SPCurlStreamContext *)userdata;
    if (context != NULL && context->cancelCallback != NULL && context->cancelCallback(context->userdata)) {
        context->wasCancelled = 1;
        return 1;
    }
    return 0;
}

static void sp_curl_configure_common(
    CURL *curl,
    const char *url,
    const char *username,
    const char *password,
    long timeoutSeconds,
    int useSSL,
    int verifyTLS,
    char *errorBuffer
) {
    curl_easy_reset(curl);
    curl_easy_setopt(curl, CURLOPT_URL, url);
    curl_easy_setopt(curl, CURLOPT_USERNAME, username == NULL ? "" : username);
    curl_easy_setopt(curl, CURLOPT_PASSWORD, password == NULL ? "" : password);
    curl_easy_setopt(curl, CURLOPT_ERRORBUFFER, errorBuffer);
    curl_easy_setopt(curl, CURLOPT_CONNECTTIMEOUT, timeoutSeconds);
    curl_easy_setopt(curl, CURLOPT_FTP_RESPONSE_TIMEOUT, timeoutSeconds);
    curl_easy_setopt(curl, CURLOPT_NOSIGNAL, 1L);
    curl_easy_setopt(curl, CURLOPT_FOLLOWLOCATION, 0L);
    curl_easy_setopt(curl, CURLOPT_FTP_USE_EPSV, 1L);
    curl_easy_setopt(curl, CURLOPT_USE_SSL, useSSL ? CURLUSESSL_ALL : CURLUSESSL_NONE);

    if (verifyTLS) {
        curl_easy_setopt(curl, CURLOPT_SSL_OPTIONS, (long)CURLSSLOPT_NATIVE_CA);
        curl_easy_setopt(curl, CURLOPT_SSL_VERIFYPEER, 1L);
        curl_easy_setopt(curl, CURLOPT_SSL_VERIFYHOST, 2L);
    } else {
        curl_easy_setopt(curl, CURLOPT_SSL_VERIFYPEER, 0L);
        curl_easy_setopt(curl, CURLOPT_SSL_VERIFYHOST, 0L);
    }
}

SPCurlSession *sp_curl_session_create(void) {
    SPCurlSession *session = (SPCurlSession *)malloc(sizeof(SPCurlSession));
    if (session == NULL) {
        return NULL;
    }
    session->curl = curl_easy_init();
    if (session->curl == NULL) {
        free(session);
        return NULL;
    }
    return session;
}

void sp_curl_session_free(SPCurlSession *session) {
    if (session == NULL) {
        return;
    }
    if (session->curl != NULL) {
        curl_easy_cleanup(session->curl);
    }
    free(session);
}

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
) {
    SPCurlResponse response;
    memset(&response, 0, sizeof(response));
    response.contentLength = -1;

    if (session == NULL || session->curl == NULL) {
        response.resultCode = CURLE_FAILED_INIT;
        response.errorMessage = sp_curl_strdup("curl_easy_init failed");
        return response;
    }
    CURL *curl = session->curl;

    SPCurlBuffer buffer;
    memset(&buffer, 0, sizeof(buffer));

    char errorBuffer[CURL_ERROR_SIZE];
    memset(errorBuffer, 0, sizeof(errorBuffer));

    sp_curl_configure_common(curl, url, username, password, timeoutSeconds, useSSL, verifyTLS, errorBuffer);
    curl_easy_setopt(curl, CURLOPT_WRITEFUNCTION, sp_curl_write_callback);
    curl_easy_setopt(curl, CURLOPT_WRITEDATA, &buffer);

    char range[96];
    memset(range, 0, sizeof(range));

    switch (kind) {
    case SPCurlTransferKindGet:
        if (length > 0) {
            snprintf(range, sizeof(range), "%lld-%lld", offset, offset + length - 1);
            curl_easy_setopt(curl, CURLOPT_RANGE, range);
        } else if (offset > 0) {
            curl_easy_setopt(curl, CURLOPT_RESUME_FROM_LARGE, (curl_off_t)offset);
        }
        break;

    case SPCurlTransferKindList:
        if (customRequest != NULL && customRequest[0] != '\0') {
            curl_easy_setopt(curl, CURLOPT_CUSTOMREQUEST, customRequest);
        }
        break;

    case SPCurlTransferKindSize:
        curl_easy_setopt(curl, CURLOPT_NOBODY, 1L);
        curl_easy_setopt(curl, CURLOPT_HEADER, 0L);
        break;
    }

    CURLcode code = curl_easy_perform(curl);
    response.resultCode = (int)code;
    curl_easy_getinfo(curl, CURLINFO_RESPONSE_CODE, &response.responseCode);

    curl_off_t contentLength = -1;
    if (curl_easy_getinfo(curl, CURLINFO_CONTENT_LENGTH_DOWNLOAD_T, &contentLength) == CURLE_OK) {
        response.contentLength = (long long)contentLength;
    }

    if (code == CURLE_OK) {
        response.data = buffer.data;
        response.dataLength = buffer.size;
    } else {
        free(buffer.data);
        const char *message = errorBuffer[0] != '\0' ? errorBuffer : curl_easy_strerror(code);
        response.errorMessage = sp_curl_strdup(message);
    }

    return response;
}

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
) {
    SPCurlSession *session = sp_curl_session_create();
    if (session == NULL) {
        SPCurlResponse response;
        memset(&response, 0, sizeof(response));
        response.contentLength = -1;
        response.resultCode = CURLE_FAILED_INIT;
        response.errorMessage = sp_curl_strdup("curl_easy_init failed");
        return response;
    }

    SPCurlResponse response = sp_curl_session_perform(
        session,
        url,
        username,
        password,
        kind,
        customRequest,
        offset,
        length,
        timeoutSeconds,
        useSSL,
        verifyTLS
    );
    sp_curl_session_free(session);
    return response;
}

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
) {
    SPCurlStreamResponse response;
    memset(&response, 0, sizeof(response));
    response.contentLength = -1;

    if (session == NULL || session->curl == NULL) {
        response.resultCode = CURLE_FAILED_INIT;
        response.errorMessage = sp_curl_strdup("curl_easy_init failed");
        return response;
    }
    CURL *curl = session->curl;

    char errorBuffer[CURL_ERROR_SIZE];
    memset(errorBuffer, 0, sizeof(errorBuffer));

    SPCurlStreamContext streamContext;
    memset(&streamContext, 0, sizeof(streamContext));
    streamContext.dataCallback = dataCallback;
    streamContext.cancelCallback = cancelCallback;
    streamContext.userdata = userdata;

    sp_curl_configure_common(curl, url, username, password, timeoutSeconds, useSSL, verifyTLS, errorBuffer);
    curl_easy_setopt(curl, CURLOPT_WRITEFUNCTION, sp_curl_stream_write_callback);
    curl_easy_setopt(curl, CURLOPT_WRITEDATA, &streamContext);
    curl_easy_setopt(curl, CURLOPT_NOPROGRESS, 0L);
    curl_easy_setopt(curl, CURLOPT_XFERINFOFUNCTION, sp_curl_stream_progress_callback);
    curl_easy_setopt(curl, CURLOPT_XFERINFODATA, &streamContext);
    curl_easy_setopt(curl, CURLOPT_BUFFERSIZE, 256L * 1024L);
    if (offset > 0) {
        curl_easy_setopt(curl, CURLOPT_RESUME_FROM_LARGE, (curl_off_t)offset);
    }

    CURLcode code = curl_easy_perform(curl);
    response.resultCode = (int)code;
    response.wasCancelled = streamContext.wasCancelled;
    response.downloadedLength = streamContext.downloadedLength;
    curl_easy_getinfo(curl, CURLINFO_RESPONSE_CODE, &response.responseCode);

    curl_off_t contentLength = -1;
    if (curl_easy_getinfo(curl, CURLINFO_CONTENT_LENGTH_DOWNLOAD_T, &contentLength) == CURLE_OK) {
        response.contentLength = (long long)contentLength;
    }

    if (code != CURLE_OK && !streamContext.wasCancelled) {
        const char *message = errorBuffer[0] != '\0' ? errorBuffer : curl_easy_strerror(code);
        response.errorMessage = sp_curl_strdup(message);
    }
    return response;
}

void sp_curl_response_free(SPCurlResponse *response) {
    if (response == NULL) {
        return;
    }
    free(response->data);
    free(response->errorMessage);
    response->data = NULL;
    response->errorMessage = NULL;
    response->dataLength = 0;
}

void sp_curl_stream_response_free(SPCurlStreamResponse *response) {
    if (response == NULL) {
        return;
    }
    free(response->errorMessage);
    response->errorMessage = NULL;
}
