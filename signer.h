#ifndef SIGNER_H
#define SIGNER_H

#include <stdint.h>

/**
 * Initialize the bare-metal P-256 signer.
 * Loads the fixed demo private key, derives the 64-byte uncompressed public
 * key (X || Y), and prints it over UART as:
 *   PUBKEY,<128-hex-chars>\r\n
 *
 * Returns 0 on success, -1 on failure.
 */
int signer_init(void);

/**
 * Format "<seq>,<claim_soh10>,<wit_soh10>,<pack_id>", hash with SHA-256,
 * and produce a 64-byte deterministic ECDSA P-256 signature (R || S).
 *
 * Returns 0 on success, -1 on failure.
 */
int signer_sign_record(uint32_t seq,
                       uint16_t claim_soh10,
                       uint16_t wit_soh10,
                       uint16_t pack_id,
                       uint8_t sig_out[64]);

/**
 * Sign a pre-computed 32-byte SHA-256 digest (e.g., from RTL sha256_rtl_core)
 * using deterministic RFC 6979 ECDSA P-256. Returns 0 on success, -1 on failure.
 */
int signer_sign_digest(const uint8_t digest[32], uint8_t sig_out[64]);

#endif /* SIGNER_H */
