#pragma once
struct smb2_context;
// Read-only diagnostics; never expose private structs to the Swift importer.
int sp_smb2_credits(const struct smb2_context *ctx);
int sp_smb2_security_mode(const struct smb2_context *ctx);
int sp_smb2_signing(const struct smb2_context *ctx);
int sp_smb2_sealing(const struct smb2_context *ctx);
int sp_smb2_multi_credit(const struct smb2_context *ctx);
int sp_smb2_out_count(const struct smb2_context *ctx);
int sp_smb2_wait_count(const struct smb2_context *ctx);
