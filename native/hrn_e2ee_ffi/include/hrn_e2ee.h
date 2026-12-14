/* C ABI of the pq-e2ee-v1 client core (hrn_e2ee_ffi). ABI version 1.
 *
 * Handles are opaque 64-bit ids (never pointers). A freed, consumed or unknown
 * handle returns HC_E_HANDLE. The caller owns every output buffer; outputs are
 * written only on HC_OK, except *out_len on HC_E_SPACE.
 * A null pointer is accepted only for an input of length 0.
 */
#ifndef HRN_E2EE_H
#define HRN_E2EE_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define HC_OK            0
#define HC_E_ARG        -1   /* null pointer, bad length, bad mode */
#define HC_E_HANDLE     -2   /* unknown or freed handle */
#define HC_E_PARSE      -3   /* wrong message size/type/version */
#define HC_E_AUTH       -4   /* fin_h or record tag mismatch */
#define HC_E_BADKEY     -5   /* all-zero X25519 output */
#define HC_E_SPACE      -6   /* out_cap too small; *out_len holds the needed size */
#define HC_E_EXHAUSTED  -7   /* record counter reached 2^32 */
#define HC_E_RNG        -8   /* OS RNG failure */

#define HC_CH_LEN       1235
#define HC_SH_LEN       1153
#define HC_CF_LEN       33
#define HC_OVERHEAD     21     /* sealed frame = plaintext payload + 21 */
#define HC_MAX_PAYLOAD  65531

int32_t hc_abi_version(void);                                   /* returns 1 */

/* secret: 32-B psk_dev (mode 0) or 16-B pair_secret (mode 1). Copied and zeroized internally. */
int32_t hc_client_start(const uint8_t *secret, size_t secret_len, uint8_t mode,
                        uint64_t *out_hs, uint8_t out_ch[1235]);

/* Once the pointer checks pass, the hs handle is consumed whatever the result:
 * a failed handshake is restarted with hc_client_start.
 * out_sas_key gets K_sas (pairing) or zeros (paired). */
int32_t hc_client_finish(uint64_t hs, const uint8_t *sh, size_t sh_len,
                         uint8_t out_cf[33], uint64_t *out_sess, uint8_t out_sas_key[32]);

int32_t hc_sas(const uint8_t sas_key[32], const uint8_t n_c[16], const uint8_t n_h[16],
               uint32_t *out_code);

/* out_len = pt_len + 21. out may be null when out_cap is 0 (size probe). */
int32_t hc_seal(uint64_t sess, uint8_t kind, uint32_t stream, const uint8_t *pt, size_t pt_len,
                uint8_t *out, size_t out_cap, size_t *out_len);

/* out_len = ct_len - 21. HC_E_SPACE does not consume the record; any other error is
 * fatal for the session: call hc_free and reconnect. */
int32_t hc_open(uint64_t sess, const uint8_t *ct, size_t ct_len,
                uint8_t *out_kind, uint32_t *out_stream, uint8_t *out, size_t out_cap,
                size_t *out_len);

void    hc_free(uint64_t handle);                               /* hs or sess; idempotent */

/* test-only, feature "kat": seed = e_c_priv(32) || mlkem_d(32) || mlkem_z(32), seed_len = 96 */
int32_t hc_client_start_seeded(const uint8_t *secret, size_t secret_len, uint8_t mode,
                               const uint8_t *seed, size_t seed_len, uint64_t *out_hs,
                               uint8_t out_ch[1235]);

#ifdef __cplusplus
}
#endif

#endif
