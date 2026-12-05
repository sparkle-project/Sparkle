#ifndef SPUMLDSAVerifier_h
#define SPUMLDSAVerifier_h

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

typedef enum {
    SPUSignatureAlgorithmMLDSA65,
} SPUSignatureAlgorithm;

enum {
    SPUMLDSA65SeedLength = 32,
    SPUMLDSA65PublicKeyLength = 1952,
    SPUMLDSA65SignatureLength = 3309,
};

bool SPUVerifySignature(SPUSignatureAlgorithm algorithm, const uint8_t *signature, size_t signatureLength, const uint8_t *message, size_t messageLength, const uint8_t *publicKey, size_t publicKeyLength);

// Linked by the release tools only.
bool SPUMLDSA65DerivePublicKey(const uint8_t seed[SPUMLDSA65SeedLength], uint8_t publicKey[SPUMLDSA65PublicKeyLength]);
bool SPUMLDSA65Sign(const uint8_t seed[SPUMLDSA65SeedLength], const uint8_t *message, size_t messageLength, uint8_t signature[SPUMLDSA65SignatureLength]);

#endif
