#include "config.h"
#include <stddef.h>
#include <stdint.h>
#include <sys/types.h>
#include <sys/uio.h>
#include <sys/socket.h>
#include <netdb.h>
#include <time.h>
#include <smb2/smb2.h>
#include <smb2/libsmb2.h>
#include "libsmb2-private.h"
#include "smb2_state.h"

static int count(const struct smb2_pdu *p) {
    int n = 0;
    for (; p; p = p->next) n++;
    return n;
}
int sp_smb2_credits(const struct smb2_context *ctx) { return ctx->credits; }
int sp_smb2_security_mode(const struct smb2_context *ctx) { return ctx->security_mode; }
int sp_smb2_signing(const struct smb2_context *ctx) { return ctx->sign; }
int sp_smb2_sealing(const struct smb2_context *ctx) { return ctx->seal; }
int sp_smb2_multi_credit(const struct smb2_context *ctx) { return ctx->supports_multi_credit; }
int sp_smb2_out_count(const struct smb2_context *ctx) { return count(ctx->outqueue); }
int sp_smb2_wait_count(const struct smb2_context *ctx) { return count(ctx->waitqueue); }
