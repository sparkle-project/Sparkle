#include "SPUMLDSAVerifier.h"

#define MLD_CONFIG_PARAMETER_SET 65
#define MLD_CONFIG_NAMESPACE_PREFIX sparkle_mldsa65
#if defined(SPARKLE_MLDSA_SIGNING)
#include <stdlib.h>
#include <string.h>

#define MLD_CONFIG_CUSTOM_RANDOMBYTES
static int mld_randombytes(uint8_t *output, size_t length)
{
    arc4random_buf(output, length);
    return 0;
}
#else
#define MLD_CONFIG_NO_SIGN_API
#define MLD_CONFIG_NO_KEYPAIR_API
#endif
#define MLD_CONFIG_EXTERNAL_API_QUALIFIER __attribute__((visibility("hidden")))
#define MLD_CONFIG_INTERNAL_API_QUALIFIER __attribute__((visibility("hidden")))
#include "mldsa_native.h"

_Static_assert(SPUMLDSA65PublicKeyLength == MLDSA65_PUBLICKEYBYTES, "Incorrect ML-DSA public key length");
_Static_assert(SPUMLDSA65SignatureLength == MLDSA65_BYTES, "Incorrect ML-DSA signature length");

bool SPUVerifySignature(SPUSignatureAlgorithm algorithm, const uint8_t *signature, size_t signatureLength, const uint8_t *message, size_t messageLength, const uint8_t *publicKey, size_t publicKeyLength)
{
    switch (algorithm) {
        case SPUSignatureAlgorithmMLDSA65:
            if (signatureLength != SPUMLDSA65SignatureLength || publicKeyLength != SPUMLDSA65PublicKeyLength) {
                return false;
            }
            // FIPS 204 pure ML-DSA over the archive bytes, with an empty context.
            return sparkle_mldsa65_verify(signature, message, messageLength, NULL, 0, publicKey) == 0;
    }

    return false;
}

#if defined(SPARKLE_MLDSA_SIGNING)
_Static_assert(SPUMLDSA65SeedLength == MLDSA65_SEEDBYTES, "Incorrect ML-DSA seed length");

bool SPUMLDSA65DerivePublicKey(const uint8_t seed[SPUMLDSA65SeedLength], uint8_t publicKey[SPUMLDSA65PublicKeyLength])
{
    uint8_t expandedKey[MLDSA65_SECRETKEYBYTES];
    int result = sparkle_mldsa65_keypair_internal(publicKey, expandedKey, seed);
    memset_s(expandedKey, sizeof(expandedKey), 0, sizeof(expandedKey));
    return result == 0;
}

bool SPUMLDSA65Sign(const uint8_t seed[SPUMLDSA65SeedLength], const uint8_t *message, size_t messageLength, uint8_t signature[SPUMLDSA65SignatureLength])
{
    uint8_t publicKey[SPUMLDSA65PublicKeyLength];
    uint8_t expandedKey[MLDSA65_SECRETKEYBYTES];
    int result = sparkle_mldsa65_keypair_internal(publicKey, expandedKey, seed);
    if (result == 0) {
        result = sparkle_mldsa65_signature(signature, message, messageLength, NULL, 0, expandedKey);
    }
    memset_s(expandedKey, sizeof(expandedKey), 0, sizeof(expandedKey));
    return result == 0;
}
#endif

#include "mldsa_native.c"
