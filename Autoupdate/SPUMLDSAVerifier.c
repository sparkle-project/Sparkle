#include "SPUMLDSAVerifier.h"

#define MLD_CONFIG_PARAMETER_SET 65
#define MLD_CONFIG_NAMESPACE_PREFIX sparkle_mldsa65
#define MLD_CONFIG_NO_SIGN_API
#define MLD_CONFIG_NO_KEYPAIR_API
#define MLD_CONFIG_EXTERNAL_API_QUALIFIER __attribute__((visibility("hidden")))
#define MLD_CONFIG_INTERNAL_API_QUALIFIER __attribute__((visibility("hidden")))
#include "mldsa_native.h"

_Static_assert(SPUMLDSA65PublicKeyLength == MLDSA65_PUBLICKEYBYTES, "Incorrect ML-DSA public key length");
_Static_assert(SPUMLDSA65SignatureLength == MLDSA65_BYTES, "Incorrect ML-DSA signature length");

bool SPUVerifyArchiveSignature(SPUSignatureAlgorithm algorithm, const uint8_t *signature, size_t signatureLength, const uint8_t *message, size_t messageLength, const uint8_t *publicKey, size_t publicKeyLength)
{
    switch (algorithm) {
        case SPUSignatureAlgorithmMLDSA65:
            if (signatureLength != SPUMLDSA65SignatureLength || publicKeyLength != SPUMLDSA65PublicKeyLength || messageLength == 0) {
                return false;
            }
            // FIPS 204 pure ML-DSA over the archive bytes, with an empty context.
            return sparkle_mldsa65_verify(signature, message, messageLength, NULL, 0, publicKey) == 0;
    }

    return false;
}

#include "mldsa_native.c"
