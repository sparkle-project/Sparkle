#ifndef SPUMLDSAVerifier_h
#define SPUMLDSAVerifier_h

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

typedef enum {
    SPUSignatureAlgorithmMLDSA65,
} SPUSignatureAlgorithm;

enum {
    SPUMLDSA65PublicKeyLength = 1952,
    SPUMLDSA65SignatureLength = 3309,
};

bool SPUVerifyArchiveSignature(SPUSignatureAlgorithm algorithm, const uint8_t *signature, size_t signatureLength, const uint8_t *message, size_t messageLength, const uint8_t *publicKey, size_t publicKeyLength);

#endif
