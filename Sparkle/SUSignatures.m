//
//  SUSignatures.m
//  Sparkle
//
//  Created by Kornel on 15/09/2018.
//  Copyright © 2018 Sparkle Project. All rights reserved.
//

#import "SUSignatures.h"
#import <assert.h>
#import "SULog.h"
#import "mldsa_native.h"
#include <CommonCrypto/CommonDigest.h>


#include "AppKitPrevention.h"

#if SPARKLE_BUILD_LEGACY_DSA_SUPPORT
static NSString *SUDSASignatureKey = @"SUDSASignature";
static NSString *SUDSASignatureStatusKey = @"SUDSASignatureStatus";
#endif
static NSString *SUEDSignatureKey = @"SUEDSignature";
static NSString *SUEDSignatureStatusKey = @"SUEDSignatureStatus";
static NSString *SUMLDSASignatureKey = @"SUMLDSASignature";
static NSString *SUMLDSASignatureStatusKey = @"SUMLDSASignatureStatus";
static NSString *SUSHA512DigestKey = @"SUSHA512Digest";
static NSString *SUSHA512DigestStatusKey = @"SUSHA512DigestStatus";

@implementation SUSignatures
{
    unsigned char _ed25519_signature[64];
    unsigned char _mldsa_signature[MLDSA87_BYTES];
    unsigned char _sha512_digest[CC_SHA512_DIGEST_LENGTH];
}

#if SPARKLE_BUILD_LEGACY_DSA_SUPPORT
@synthesize dsaSignature = _dsaSignature;
@synthesize dsaSignatureStatus = _dsaSignatureStatus;
#endif
@synthesize ed25519SignatureStatus = _ed25519SignatureStatus;
@synthesize mlDsaSignatureStatus = _mlDsaSignatureStatus;
@synthesize sha512DigestStatus = _sha512DigestStatus;

static SUSigningInputStatus decode(NSString *str, NSData * __strong *outData) {
    if (str == nil) {
        return SUSigningInputStatusAbsent;
    }

    NSString *stripped = [str stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    NSData *result = [[NSData alloc] initWithBase64EncodedString:stripped options:(NSDataBase64DecodingOptions)0];
    if (!result) {
        return SUSigningInputStatusInvalid;
    }
    *outData = result;
    return SUSigningInputStatusPresent;
}

- (instancetype)initWithEd:(NSString * _Nullable)maybeEd25519
                     mlDsa:(NSString * _Nullable)maybeMLDSA
              sha512Digest:(NSString * _Nullable)maybeSHA512Digest
#if SPARKLE_BUILD_LEGACY_DSA_SUPPORT
                       dsa:(NSString * _Nullable)maybeDsa
#endif
{
    self = [super init];
    if (self) {
#if SPARKLE_BUILD_LEGACY_DSA_SUPPORT
        _dsaSignatureStatus = decode(maybeDsa, &_dsaSignature);
        if (_dsaSignatureStatus == SUSigningInputStatusInvalid) {
            SULog(SULogLevelError, @"The provided DSA signature could not be decoded.");
        }
#endif
        if (maybeEd25519 != nil) {
            NSData *data = nil;
            _ed25519SignatureStatus = decode(maybeEd25519, &data);
            if (data) {
                if ([data length] == sizeof(_ed25519_signature)) {
                    [data getBytes:_ed25519_signature length:sizeof(_ed25519_signature)];
                } else {
                    _ed25519SignatureStatus = SUSigningInputStatusInvalid;
                }
            }

            if (_ed25519SignatureStatus == SUSigningInputStatusInvalid) {
                SULog(SULogLevelError, @"The provided EdDSA signature could not be decoded.");
            }
        }

        if (maybeMLDSA != nil) {
            NSData *data = nil;
            _mlDsaSignatureStatus = decode(maybeMLDSA, &data);
            if (data != nil) {
                if ([data length] == sizeof(_mldsa_signature)) {
                    [data getBytes:_mldsa_signature length:sizeof(_mldsa_signature)];
                } else {
                    _mlDsaSignatureStatus = SUSigningInputStatusInvalid;
                }
            }

            if (_mlDsaSignatureStatus == SUSigningInputStatusInvalid) {
                SULog(SULogLevelError, @"The provided ML-DSA signature could not be decoded.");
            }
        }

        if (maybeSHA512Digest != nil) {
            NSData *data = nil;
            _sha512DigestStatus = decode(maybeSHA512Digest, &data);
            if (data != nil) {
                if ([data length] == sizeof(_sha512_digest)) {
                    [data getBytes:_sha512_digest length:sizeof(_sha512_digest)];
                } else {
                    _sha512DigestStatus = SUSigningInputStatusInvalid;
                }
            }

            if (_sha512DigestStatus == SUSigningInputStatusInvalid) {
                SULog(SULogLevelError, @"The provided SHA-512 digest could not be decoded.");
            }
        }
    }
    return self;
}

- (SUSignatures *)signaturesWithMLDSASignature:(NSString * _Nullable)mlDsa
{
    SUSignatures *signatures = [[SUSignatures alloc] initWithEd:nil
                                                          mlDsa:mlDsa
                                                   sha512Digest:nil
#if SPARKLE_BUILD_LEGACY_DSA_SUPPORT
                                                            dsa:nil
#endif
    ];
#if SPARKLE_BUILD_LEGACY_DSA_SUPPORT
    signatures->_dsaSignature = _dsaSignature;
    signatures->_dsaSignatureStatus = _dsaSignatureStatus;
#endif
    memcpy(signatures->_ed25519_signature, _ed25519_signature, sizeof(_ed25519_signature));
    signatures->_ed25519SignatureStatus = _ed25519SignatureStatus;
    memcpy(signatures->_sha512_digest, _sha512_digest, sizeof(_sha512_digest));
    signatures->_sha512DigestStatus = _sha512DigestStatus;
    return signatures;
}

- (const unsigned char *)ed25519Signature {
    if (_ed25519SignatureStatus == SUSigningInputStatusPresent) {
        return _ed25519_signature;
    }
    return NULL;
}

- (const unsigned char *)mlDsaSignature {
    if (_mlDsaSignatureStatus == SUSigningInputStatusPresent) {
        return _mldsa_signature;
    }
    return NULL;
}

- (const unsigned char *)sha512Digest {
    if (_sha512DigestStatus == SUSigningInputStatusPresent) {
        return _sha512_digest;
    }
    return NULL;
}

static BOOL decodeStatus(NSCoder *decoder, NSString *key, SUSigningInputStatus *outStatus) {
    NSInteger rawValue = [decoder decodeIntegerForKey:key];
    if (rawValue < 0 || rawValue > SUSigningInputStatusLastValidCase) {
        return NO;
    }
    *outStatus = (SUSigningInputStatus)rawValue;
    return YES;
}

- (instancetype)initWithCoder:(NSCoder *)decoder
{
    self = [super init];
    if (self) {
#if SPARKLE_BUILD_LEGACY_DSA_SUPPORT
        if (!decodeStatus(decoder, SUDSASignatureStatusKey, &_dsaSignatureStatus)) {
            return nil;
        }

        NSData *dsaSignature = [decoder decodeObjectOfClass:[NSData class] forKey:SUDSASignatureKey];
        if (dsaSignature) {
            _dsaSignature = dsaSignature;
        }
#endif

        if (!decodeStatus(decoder, SUEDSignatureStatusKey, &_ed25519SignatureStatus)) {
            return nil;
        }

        NSData *edSignature = [decoder decodeObjectOfClass:[NSData class] forKey:SUEDSignatureKey];
        if (edSignature) {
            if (edSignature.length != sizeof(_ed25519_signature)) {
                return nil;
            }
            [edSignature getBytes:_ed25519_signature length:sizeof(_ed25519_signature)];
        } else if (_ed25519SignatureStatus == SUSigningInputStatusPresent) {
            return nil;
        }

        if (!decodeStatus(decoder, SUMLDSASignatureStatusKey, &_mlDsaSignatureStatus)) {
            return nil;
        }

        NSData *mlDsaSignature = [decoder decodeObjectOfClass:[NSData class] forKey:SUMLDSASignatureKey];
        if (mlDsaSignature != nil) {
            if (mlDsaSignature.length != sizeof(_mldsa_signature)) {
                return nil;
            }
            [mlDsaSignature getBytes:_mldsa_signature length:sizeof(_mldsa_signature)];
        } else if (_mlDsaSignatureStatus == SUSigningInputStatusPresent) {
            return nil;
        }

        if (!decodeStatus(decoder, SUSHA512DigestStatusKey, &_sha512DigestStatus)) {
            return nil;
        }

        NSData *sha512Digest = [decoder decodeObjectOfClass:[NSData class] forKey:SUSHA512DigestKey];
        if (sha512Digest != nil) {
            if (sha512Digest.length != sizeof(_sha512_digest)) {
                return nil;
            }
            [sha512Digest getBytes:_sha512_digest length:sizeof(_sha512_digest)];
        } else if (_sha512DigestStatus == SUSigningInputStatusPresent) {
            return nil;
        }
    }
    return self;
}

- (void)encodeWithCoder:(NSCoder *)coder
{
#if SPARKLE_BUILD_LEGACY_DSA_SUPPORT
    [coder encodeInteger:_dsaSignatureStatus forKey:SUDSASignatureStatusKey];
    if (_dsaSignature) {
        [coder encodeObject:_dsaSignature forKey:SUDSASignatureKey];
    }
#endif
    [coder encodeInteger:_ed25519SignatureStatus forKey:SUEDSignatureStatusKey];
    if ([self ed25519Signature] != NULL) {
        NSData *edSignature = [NSData dataWithBytesNoCopy:&_ed25519_signature length:sizeof(_ed25519_signature) freeWhenDone:false];
        [coder encodeObject:edSignature forKey:SUEDSignatureKey];
    }
    [coder encodeInteger:_mlDsaSignatureStatus forKey:SUMLDSASignatureStatusKey];
    if ([self mlDsaSignature] != NULL) {
        NSData *mlDsaSignature = [NSData dataWithBytesNoCopy:&_mldsa_signature length:sizeof(_mldsa_signature) freeWhenDone:false];
        [coder encodeObject:mlDsaSignature forKey:SUMLDSASignatureKey];
    }
    [coder encodeInteger:_sha512DigestStatus forKey:SUSHA512DigestStatusKey];
    if ([self sha512Digest] != NULL) {
        NSData *sha512Digest = [NSData dataWithBytesNoCopy:&_sha512_digest length:sizeof(_sha512_digest) freeWhenDone:false];
        [coder encodeObject:sha512Digest forKey:SUSHA512DigestKey];
    }
}

+ (BOOL)supportsSecureCoding {
    return YES;
}

@end

@implementation SUPublicKeys
{
    unsigned char _ed25519_public_key[32];
    unsigned char _mldsa_public_key[MLDSA87_PUBLICKEYBYTES];
}

@synthesize dsaPubKey = _dsaPubKey;
@synthesize ed25519PubKeyStatus = _ed25519PubKeyStatus;
@synthesize mlDsaPubKeyStatus = _mlDsaPubKeyStatus;

- (instancetype)initWithEd:(NSString * _Nullable)maybeEd25519
                     mlDsa:(NSString * _Nullable)maybeMLDSA
                       dsa:(NSString * _Nullable)maybeDsa
{
    self = [super init];
    if (self) {
        _dsaPubKey = maybeDsa;
        if (maybeEd25519 != nil) {
            NSData *ed = nil;
            _ed25519PubKeyStatus = decode(maybeEd25519, &ed);
            if (ed) {
                if ([ed length] == sizeof(_ed25519_public_key)) {
                    [ed getBytes:_ed25519_public_key length:sizeof(_ed25519_public_key)];
                } else {
                    _ed25519PubKeyStatus = SUSigningInputStatusInvalid;
                }
            }

            if (_ed25519PubKeyStatus == SUSigningInputStatusInvalid) {
                SULog(SULogLevelError, @"The provided public EdDSA key could not be decoded.");
            }
        }

        if (maybeMLDSA != nil) {
            NSData *mlDsa = nil;
            _mlDsaPubKeyStatus = decode(maybeMLDSA, &mlDsa);
            if (mlDsa) {
                if ([mlDsa length] == sizeof(_mldsa_public_key)) {
                    [mlDsa getBytes:_mldsa_public_key length:sizeof(_mldsa_public_key)];
                } else {
                    _mlDsaPubKeyStatus = SUSigningInputStatusInvalid;
                }
            }

            if (_mlDsaPubKeyStatus == SUSigningInputStatusInvalid) {
                SULog(SULogLevelError, @"The provided public ML-DSA key could not be decoded.");
            } else if (_ed25519PubKeyStatus != SUSigningInputStatusPresent) {
                _mlDsaPubKeyStatus = SUSigningInputStatusInvalid;
                SULog(SULogLevelError, @"The provided public ML-DSA key requires a valid public EdDSA key to also be provided.");
            }
        }
    }
    return self;
}

- (SUSigningInputStatus)dsaPubKeyStatus {
    // We don't currently do any prevalidation of DSA public keys,
    // so this is always going to be "present" or "absent".
    return (_dsaPubKey != nil) ? SUSigningInputStatusPresent : SUSigningInputStatusAbsent;
}

- (const unsigned char *)ed25519PubKey {
    if (_ed25519PubKeyStatus == SUSigningInputStatusPresent) {
        return _ed25519_public_key;
    }
    return NULL;
}

- (const unsigned char *)mlDsaPubKey {
    if (_mlDsaPubKeyStatus == SUSigningInputStatusPresent) {
        return _mldsa_public_key;
    }
    return NULL;
}

- (BOOL)hasAnyKeys {
    return (_ed25519PubKeyStatus != SUSigningInputStatusAbsent) ||
            (_mlDsaPubKeyStatus != SUSigningInputStatusAbsent) ||
            ([self dsaPubKeyStatus] != SUSigningInputStatusAbsent);
}

@end
