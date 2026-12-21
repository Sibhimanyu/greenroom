/*
 * labpairing.h: the C ABI of the Greenroom Lab pairing exchange (SPAKE2 over Ed25519, then HMAC-SHA256
 * confirmations bound to both TLS certificate fingerprints). Hand-written to match pairing-ffi/src/lib.rs;
 * the same code the labagent service runs (Lab/Agent/src/pairing.rs). Protocol: Lab/Agent/PROTOCOL.md section 5.
 *
 * One LabPairing is one pairing attempt. The host's steps:
 *
 *   p = lab_pairing_new(LAB_PAIRING_HOST, "123456");
 *   lab_pairing_message(p, buf, sizeof buf, &n);            // send as pair.spake (base64)
 *   ... receive the agent's pair.spake message bytes ...
 *   lab_pairing_finish(p, agent_msg, agent_len, host_fp, agent_fp);   // fingerprints the host OBSERVED in TLS
 *   lab_pairing_my_mac(p, mac, sizeof mac);                 // send as pair.confirm
 *   ... receive the agent's pair.confirm ...
 *   if (lab_pairing_verify_peer_mac(p, agent_mac) == 1) send pair.done;
 *   lab_pairing_free(p);
 *
 * Fingerprints are the 64-character lowercase hex SHA-256 of the DER certificate.
 * Thread safety: one LabPairing must not be used from two threads at once.
 */
#ifndef LABPAIRING_H
#define LABPAIRING_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct LabPairing LabPairing;

#define LAB_PAIRING_HOST  0
#define LAB_PAIRING_AGENT 1   /* tests and tools; the service uses labagent::pairing directly */

#define LAB_PAIRING_OK            0
#define LAB_PAIRING_ERR_ARG      (-1)  /* null pointer, bad role, bad UTF-8, or a code that is not six digits */
#define LAB_PAIRING_ERR_STATE    (-2)  /* called out of order */
#define LAB_PAIRING_ERR_PEER     (-3)  /* the peer's SPAKE2 message is not a valid point */
#define LAB_PAIRING_ERR_BUFFER   (-4)  /* output buffer too small */
#define LAB_PAIRING_ERR_INTERNAL (-5)  /* a panic was caught */

#define LAB_PAIRING_MESSAGE_LEN   33   /* a SPAKE2 message: side byte + 32-byte point */
#define LAB_PAIRING_MAC_HEX_LEN   64   /* a confirmation MAC as lowercase hex (buffers need +1 for the NUL) */

/* NULL when `role` is unknown or `code` is not exactly six ASCII digits. */
LabPairing *lab_pairing_new(int role, const char *code);
void lab_pairing_free(LabPairing *p);

/* This side's SPAKE2 message (LAB_PAIRING_MESSAGE_LEN bytes). */
int lab_pairing_message(const LabPairing *p, uint8_t *out, size_t cap, size_t *len);

/* Combines the peer's message. A wrong code still returns OK here; only the MACs reveal it. */
int lab_pairing_finish(LabPairing *p, const uint8_t *peer, size_t peer_len,
                       const char *host_fingerprint, const char *agent_fingerprint);

/* This side's confirmation MAC: 64 hex characters + NUL (cap >= 65). */
int lab_pairing_my_mac(const LabPairing *p, char *out, size_t cap);

/* 1 = the peer's MAC verifies, 0 = it does not (wrong code or a man in the middle), < 0 = error. */
int lab_pairing_verify_peer_mac(const LabPairing *p, const char *mac_hex);

uint32_t lab_pairing_abi_version(void);

#ifdef __cplusplus
}
#endif

#endif /* LABPAIRING_H */
