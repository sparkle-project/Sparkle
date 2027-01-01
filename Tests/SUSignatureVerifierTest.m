//
//  SUSignatureVerifierTest.m
//  Sparkle
//
//  Created by Kornel on 25/07/2014.
//  Copyright (c) 2014 Sparkle Project. All rights reserved.
//

#import <Foundation/Foundation.h>
#import <XCTest/XCTest.h>
#import "SUSignatureVerifier.h"
#import "SUSignatures.h"
#import "mldsa_native.h"
#include <CommonCrypto/CommonDigest.h>

@interface SUSignatureVerifierTest : XCTestCase
@end

@implementation SUSignatureVerifierTest
{
    NSString *_testFile;
    NSString *_pubDSAKeyFile;
    NSString *_pubEdKey;
    NSString *_pubMLDSAKey;
    NSString *_edSig;
    NSString *_wrongEdSig;
    NSString *_mlDsaSig;
    NSString *_mlDsaSigOfOtherData;
    NSString *_mlDsaSigFromOtherKey;
    NSString *_sha512Digest;
    NSString *_sha512DigestOfOtherData;
}

static const uint8_t SUTestMLDSASeed[MLDSA_SEEDBYTES] = {206, 158, 249, 88, 235, 136, 246, 126, 24, 56, 183, 90, 240, 76, 23, 89, 85, 190, 139, 16, 87, 237, 57, 32, 63, 71, 193, 224, 96, 7, 157, 9};

static const uint8_t SUTestOtherMLDSASeed[MLDSA_SEEDBYTES] = {1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22, 23, 24, 25, 26, 27, 28, 29, 30, 31, 32};

static NSString *createMLDSAPublicKey(const uint8_t *seed)
{
    uint8_t publicKey[MLDSA87_PUBLICKEYBYTES];
    uint8_t secretKey[MLDSA87_SECRETKEYBYTES];
    if (mldsa_sparkle_keypair_internal(publicKey, secretKey, seed) != 0) {
        return nil;
    }
    return [[NSData dataWithBytes:publicKey length:sizeof(publicKey)] base64EncodedStringWithOptions:(NSDataBase64EncodingOptions)0];
}

static NSString *createMLDSASignature(NSData *data, const uint8_t *seed)
{
    uint8_t publicKey[MLDSA87_PUBLICKEYBYTES];
    uint8_t secretKey[MLDSA87_SECRETKEYBYTES];
    if (mldsa_sparkle_keypair_internal(publicKey, secretKey, seed) != 0) {
        return nil;
    }
    
    uint8_t signature[MLDSA87_BYTES];
    if (mldsa_sparkle_signature(signature, (const uint8_t *)data.bytes, data.length, NULL, 0, secretKey) != 0) {
        return nil;
    }
    return [[NSData dataWithBytes:signature length:sizeof(signature)] base64EncodedStringWithOptions:(NSDataBase64EncodingOptions)0];
}

static NSString *createSHA512Digest(NSData *data)
{
    unsigned char digest[CC_SHA512_DIGEST_LENGTH];
    CC_SHA512(data.bytes, (CC_LONG)data.length, digest);
    return [[NSData dataWithBytes:digest length:sizeof(digest)] base64EncodedStringWithOptions:(NSDataBase64EncodingOptions)0];
}

- (void)setUp
{
    [super setUp];

    _testFile = [[NSBundle bundleForClass:[self class]] pathForResource:@"signed-test-file" ofType:@"txt"];
    _pubDSAKeyFile = [[NSBundle bundleForClass:[self class]] pathForResource:@"test-pubkey" ofType:@"pem"];
    _pubEdKey = @"rhHib+w769W2/6/t+oM1ZxgjBB93BfBKMLO0Qo1etQs=";
    _edSig = @"EIawm2YkDZ2gBfkEMF2+1VuuTeXnCGZOdnMdVgPPvDZioq7bvDayXqKkIIzSjKMmeFdcFJOHdnba5ZV60+gPBw==";
    _wrongEdSig = @"wTcpXCgWoa4NrJpsfzS61FXJIbv963//12U2ef9xstzVOLPHYK2N4/ojgpDV5N1/NGG1uWMBgK+kEWp0Z5zMDQ==";
    
    NSData *testFileData = [NSData dataWithContentsOfFile:_testFile];
    NSData *otherData = [@"different data" dataUsingEncoding:NSUTF8StringEncoding];
    
    _pubMLDSAKey = createMLDSAPublicKey(SUTestMLDSASeed);
    _mlDsaSig = createMLDSASignature(testFileData, SUTestMLDSASeed);
    _mlDsaSigOfOtherData = createMLDSASignature(otherData, SUTestMLDSASeed);
    _mlDsaSigFromOtherKey = createMLDSASignature(testFileData, SUTestOtherMLDSASeed);
    _sha512Digest = createSHA512Digest(testFileData);
    _sha512DigestOfOtherData = createSHA512Digest(otherData);
    
    XCTAssertNotNil(_pubMLDSAKey);
    XCTAssertNotNil(_mlDsaSig);
    XCTAssertNotNil(_mlDsaSigOfOtherData);
    XCTAssertNotNil(_mlDsaSigFromOtherKey);
}

- (void)testVerifyFileAtPathUsingDSA
{
    NSString *pubKey = [NSString stringWithContentsOfFile:_pubDSAKeyFile encoding:NSASCIIStringEncoding error:nil];
    XCTAssertNotNil(pubKey, @"Public key must be readable");

    NSString *validSig = @"MCwCFCIHCIYYkfZavNzTitTW5tlRp/k5AhQ40poFytqcVhIYdCxQznaXeJPJDQ==";

    NSError *error = nil;
    
#if SPARKLE_BUILD_LEGACY_DSA_SUPPORT
    XCTAssertTrue([self checkFile:_testFile
                       withDSAKey:pubKey
                        signature:validSig
                            error:&error],
                  @"Expected valid signature: %@", error);
#else
    XCTAssertFalse([self checkFile:_testFile
                        withDSAKey:pubKey
                         signature:validSig
                             error:&error],
                  @"Expected DSA verification to fail: %@", error);
#endif

    XCTAssertFalse([self checkFile:_testFile
                        withDSAKey:@"lol"
                         signature:validSig
                             error:&error],
                   @"Invalid pubkey: %@", error);

    XCTAssertFalse([self checkFile:_pubDSAKeyFile
                        withDSAKey:pubKey
                         signature:validSig
                             error:&error],
                   @"Wrong file checked: %@", error);

    XCTAssertFalse([self checkFile:_testFile
                        withDSAKey:pubKey
                         signature:@"MCwCFCIHCiYYkfZavNzTitTW5tlRp/k5AhQ40poFytqcVhIYdCxQznaXeJPJDQ=="
                             error:&error],
                   @"Expected invalid signature: %@", error);

#if SPARKLE_BUILD_LEGACY_DSA_SUPPORT
    XCTAssertTrue([self checkFile:_testFile
                       withDSAKey:pubKey
                        signature:@"MC0CFAsKO7cq2q7L5/FWe6ybVIQkwAwSAhUA2Q8GKsE309eugi/v3Kh1W3w3N8c="
                            error:&error],
                  @"Expected valid signature: %@", error);
#else
    XCTAssertFalse([self checkFile:_testFile
                        withDSAKey:pubKey
                         signature:@"MC0CFAsKO7cq2q7L5/FWe6ybVIQkwAwSAhUA2Q8GKsE309eugi/v3Kh1W3w3N8c="
                             error:&error],
                  @"Expected DSA verification to fail: %@", error);
#endif

    XCTAssertFalse([self checkFile:_testFile
                        withDSAKey:pubKey
                         signature:@"MC0CFAsKO7cq2q7L5/FWe6ybVIQkwAwSAhUA2Q8GKsE309eugi/v3Kh1W3w3N8"
                             error:&error],
                   @"Expected invalid signature: %@", error);
}

- (void)testVerifyFileAtPathUsingED25519
{
    NSError *error = nil;
    
    XCTAssertTrue([self checkFile:_testFile
                        withEdKey:_pubEdKey
                        signature:_edSig
                            error:&error],
                  @"Expected valid signature: %@", error);

    XCTAssertFalse([self checkFile:_testFile
                         withEdKey:@"lol"
                         signature:_edSig
                             error:&error],
                   @"Invalid pubkey: %@", error);

    XCTAssertFalse([self checkFile:_pubDSAKeyFile
                         withEdKey:_pubEdKey
                         signature:_edSig
                             error:&error],
                   @"Wrong file checked: %@", error);

    XCTAssertFalse([self checkFile:_testFile
                         withEdKey:_pubEdKey
                         signature:_wrongEdSig
                             error:&error],
                   @"Expected wrong signature: %@", error);

    XCTAssertFalse([self checkFile:_testFile
                         withEdKey:_pubEdKey
                         signature:@"lol"
                             error:&error],
                   @"Invalid signature: %@", error);
}

- (BOOL)checkFile:(NSString *)aFile withDSAKey:(NSString *)pubKey signature:(NSString *)sigString error:(NSError * __autoreleasing *)error
{
    SUPublicKeys *pubKeys = [[SUPublicKeys alloc] initWithEd:nil mlDsa:nil dsa:pubKey];
    SUSignatureVerifier *v = [[SUSignatureVerifier alloc] initWithPublicKeys:pubKeys];

    SUSignatures *sig = [[SUSignatures alloc] initWithEd:nil
                                                   mlDsa:nil
                                            sha512Digest:nil
#if SPARKLE_BUILD_LEGACY_DSA_SUPPORT
                                                     dsa:sigString
#endif
    ];

    return [v verifyFileAtPath:aFile signatures:sig verifierInformation:nil error:error];
}

static SUSignatures *createSignatures(NSString *edString, NSString *dsaString)
{
#if !SPARKLE_BUILD_LEGACY_DSA_SUPPORT
    (void)dsaString;
#endif
    
    SUSignatures *sig = [[SUSignatures alloc] initWithEd:edString
                                                   mlDsa:nil
                                            sha512Digest:nil
#if SPARKLE_BUILD_LEGACY_DSA_SUPPORT
                                                     dsa:dsaString
#endif
    ];
    
    return sig;
}

- (BOOL)checkFile:(NSString *)aFile withEdKey:(NSString *)pubKey signature:(NSString *)sigString error:(NSError * __autoreleasing *)error
{
    SUPublicKeys *pubKeys = [[SUPublicKeys alloc] initWithEd:pubKey
                                                       mlDsa:nil
                                                         dsa:nil];
    
    SUSignatureVerifier *v = [[SUSignatureVerifier alloc] initWithPublicKeys:pubKeys];

    SUSignatures *sig = createSignatures(sigString, nil);

    return [v verifyFileAtPath:aFile signatures:sig verifierInformation:nil error:error];
}

- (void)testVerifyFileWithBothKeys
{
    NSString *dsaKey = [NSString stringWithContentsOfFile:_pubDSAKeyFile encoding:NSASCIIStringEncoding error:nil];
    XCTAssertNotNil(dsaKey, @"Public key must be readable");

    SUPublicKeys *pubKeys = [[SUPublicKeys alloc] initWithEd:_pubEdKey mlDsa:nil dsa:dsaKey];
    SUSignatureVerifier *v = [[SUSignatureVerifier alloc] initWithPublicKeys:pubKeys];
    NSError *error = nil;

    XCTAssertFalse([v verifyFileAtPath:_testFile
                            signatures:createSignatures(nil, nil) verifierInformation:nil error:&error],
                   @"Fail if no signatures are provided: %@", error);
    XCTAssertFalse([v verifyFileAtPath:_testFile
                            signatures:createSignatures(@"lol", @"lol") verifierInformation:nil error:&error],
                   @"Fail if both signatures are invalid: %@", error);

    NSString *dsaSig = @"MCwCFCIHCIYYkfZavNzTitTW5tlRp/k5AhQ40poFytqcVhIYdCxQznaXeJPJDQ==";
    NSString *wrongDSASig = @"MCwCFCIHCiYYkfZavNzTitTW5tlRp/k5AhQ40poFytqcVhIYdCxQznaXeJPJDQ==";

    XCTAssertFalse([v verifyFileAtPath:_testFile
                            signatures:createSignatures(nil, dsaSig) verifierInformation:nil error:&error],
                  @"EdDSA signature must be present if app has EdDSA key: %@", error);
    
    XCTAssertTrue([v verifyFileAtPath:_testFile
                           signatures:createSignatures(_edSig, nil) verifierInformation:nil error:&error],
                   @"Allow just an EdDSA signature if that's all that's available: %@", error);

    XCTAssertFalse([v verifyFileAtPath:_testFile
                            signatures:createSignatures(_wrongEdSig, dsaSig) verifierInformation:nil error:&error],
                   @"Fail on a bad Ed25519 signature regardless: %@", error);
    XCTAssertTrue([v verifyFileAtPath:_testFile
                           signatures:createSignatures(_edSig, wrongDSASig) verifierInformation:nil error:&error],
                   @"Allow bad DSA signature if EdDSA signature is good: %@", error);

    XCTAssertFalse([v verifyFileAtPath:_testFile
                            signatures:createSignatures(@"lol", dsaSig) verifierInformation:nil error:&error],
                   @"Fail if the Ed25519 signature is invalid: %@", error);
    
#if SPARKLE_BUILD_LEGACY_DSA_SUPPORT
    XCTAssertFalse([v verifyFileAtPath:_testFile
                            signatures:createSignatures(_edSig, @"lol") verifierInformation:nil error:&error],
                   @"Fail if invalid DSA signature is used even if EdDSA signature is good: %@", error);
#else
    XCTAssertTrue([v verifyFileAtPath:_testFile
                           signatures:createSignatures(_edSig, @"lol") verifierInformation:nil error:&error],
                   @"Allow invalid DSA signature if EdDSA signature is good: %@", error);
#endif

    XCTAssertTrue([v verifyFileAtPath:_testFile
                           signatures:createSignatures(_edSig, dsaSig) verifierInformation:nil error:&error],
                  @"Pass if both are valid: %@", error);
}

- (void)testVerifyFileWithWrongKey
{
    NSError *error = nil;
    
    NSString *dsaSig = @"MCwCFCIHCIYYkfZavNzTitTW5tlRp/k5AhQ40poFytqcVhIYdCxQznaXeJPJDQ==";
    
    NSString *dsaKey = [NSString stringWithContentsOfFile:_pubDSAKeyFile encoding:NSASCIIStringEncoding error:nil];
    XCTAssertNotNil(dsaKey, @"Public key must be readable");
    
    SUPublicKeys *dsaOnlyKeys = [[SUPublicKeys alloc] initWithEd:nil mlDsa:nil dsa:dsaKey];
    SUSignatureVerifier *dsaOnlyVerifier = [[SUSignatureVerifier alloc] initWithPublicKeys:dsaOnlyKeys];

    XCTAssertFalse([dsaOnlyVerifier verifyFileAtPath:_testFile
                                          signatures:createSignatures(_edSig, nil) verifierInformation:nil error:&error],
                   @"DSA cannot verify an Ed signature: %@", error);
    
    SUPublicKeys *edOnlyKeys = [[SUPublicKeys alloc] initWithEd:_pubEdKey
                                                          mlDsa:nil
                                                            dsa:nil];
    SUSignatureVerifier *edOnlyVerifier = [[SUSignatureVerifier alloc] initWithPublicKeys:edOnlyKeys];

    {
        SUSignatures *signatures = createSignatures(nil, dsaSig);
        XCTAssertFalse([edOnlyVerifier verifyFileAtPath:_testFile
                                             signatures:signatures
                                    verifierInformation:nil
                                                  error:&error],
                       @"Ed cannot verify an DSA signature: %@", error);
    }

}

- (void)testValidatePath
{
    NSString *dsaStr = [NSString stringWithContentsOfFile:_pubDSAKeyFile encoding:NSASCIIStringEncoding error:nil];
    XCTAssertNotNil(dsaStr);
    SUPublicKeys *pubkeys = [[SUPublicKeys alloc] initWithEd:nil mlDsa:nil dsa:dsaStr];
    XCTAssertNotNil(pubkeys);
    XCTAssertNotNil(pubkeys.dsaPubKey);

    SUSignatures *sig = createSignatures(nil, @"MC0CFFMF3ha5kjvrJ9JTpTR8BenPN9QUAhUAzY06JRdtP17MJewxhK0twhvbKIE=");
    XCTAssertNotNil(sig);
#if SPARKLE_BUILD_LEGACY_DSA_SUPPORT
    XCTAssertNotNil(sig.dsaSignature);
#endif

    NSError *error = nil;
#if SPARKLE_BUILD_LEGACY_DSA_SUPPORT
    XCTAssertTrue([SUSignatureVerifier validatePath:_testFile withSignatures:sig withPublicKeys:pubkeys verifierInformation:nil error:&error], @"Expected valid signature: %@", error);
#else
    XCTAssertFalse([SUSignatureVerifier validatePath:_testFile withSignatures:sig withPublicKeys:pubkeys verifierInformation:nil error:&error], @"Expected verification to fail due to disabling DSA: %@", error);
#endif
}

static SUSignatures *createHybridSignatures(NSString *edString, NSString *mlDsaString, NSString *sha512DigestString)
{
    return [[SUSignatures alloc] initWithEd:edString
                                      mlDsa:mlDsaString
                               sha512Digest:sha512DigestString
#if SPARKLE_BUILD_LEGACY_DSA_SUPPORT
                                        dsa:nil
#endif
    ];
}

- (void)testVerifyFileWithEdDSAAndMLDSAKeys
{
    SUPublicKeys *pubKeys = [[SUPublicKeys alloc] initWithEd:_pubEdKey mlDsa:_pubMLDSAKey dsa:nil];
    XCTAssertEqual(pubKeys.mlDsaPubKeyStatus, SUSigningInputStatusPresent);
    
    SUSignatureVerifier *v = [[SUSignatureVerifier alloc] initWithPublicKeys:pubKeys];
    NSError *error = nil;
    
    XCTAssertTrue([v verifyFileAtPath:_testFile signatures:createHybridSignatures(_edSig, _mlDsaSig, nil) verifierInformation:nil error:&error],
                  @"Pass if both EdDSA and ML-DSA signatures are valid: %@", error);
    
    XCTAssertFalse([v verifyFileAtPath:_testFile signatures:createHybridSignatures(_edSig, nil, nil) verifierInformation:nil error:&error],
                   @"ML-DSA signature must be present if app has ML-DSA key: %@", error);
    
    XCTAssertFalse([v verifyFileAtPath:_testFile signatures:createHybridSignatures(nil, _mlDsaSig, nil) verifierInformation:nil error:&error],
                   @"EdDSA signature must be present if app has EdDSA key: %@", error);
    
    XCTAssertFalse([v verifyFileAtPath:_testFile signatures:createHybridSignatures(_edSig, _mlDsaSigOfOtherData, nil) verifierInformation:nil error:&error],
                   @"Fail if ML-DSA signature is for different data: %@", error);
    
    XCTAssertFalse([v verifyFileAtPath:_testFile signatures:createHybridSignatures(_edSig, _mlDsaSigFromOtherKey, nil) verifierInformation:nil error:&error],
                   @"Fail if ML-DSA signature is from a different key: %@", error);
    
    XCTAssertFalse([v verifyFileAtPath:_testFile signatures:createHybridSignatures(_edSig, @"lol", nil) verifierInformation:nil error:&error],
                   @"Fail if ML-DSA signature is invalid: %@", error);
    
    XCTAssertFalse([v verifyFileAtPath:_testFile signatures:createHybridSignatures(_edSig, [_mlDsaSig substringFromIndex:4], nil) verifierInformation:nil error:&error],
                   @"Fail if ML-DSA signature has the wrong length: %@", error);
    
    XCTAssertFalse([v verifyFileAtPath:_testFile signatures:createHybridSignatures(_wrongEdSig, _mlDsaSig, nil) verifierInformation:nil error:&error],
                   @"Fail on a bad EdDSA signature even if ML-DSA signature is good: %@", error);
    
    XCTAssertFalse([v verifyFileAtPath:_pubDSAKeyFile signatures:createHybridSignatures(_edSig, _mlDsaSig, nil) verifierInformation:nil error:&error],
                   @"Wrong file checked: %@", error);
}

- (void)testVerifyFileWithEdDSAKeyIgnoresMLDSASignature
{
    SUPublicKeys *pubKeys = [[SUPublicKeys alloc] initWithEd:_pubEdKey mlDsa:nil dsa:nil];
    SUSignatureVerifier *v = [[SUSignatureVerifier alloc] initWithPublicKeys:pubKeys];
    NSError *error = nil;
    
    XCTAssertTrue([v verifyFileAtPath:_testFile signatures:createHybridSignatures(_edSig, _mlDsaSig, nil) verifierInformation:nil error:&error],
                  @"Pass with valid EdDSA and ML-DSA signatures: %@", error);
    
    XCTAssertTrue([v verifyFileAtPath:_testFile signatures:createHybridSignatures(_edSig, _mlDsaSigOfOtherData, nil) verifierInformation:nil error:&error],
                  @"ML-DSA signature isn't checked if app has no ML-DSA key: %@", error);
    
    XCTAssertTrue([v verifyFileAtPath:_testFile signatures:createHybridSignatures(_edSig, @"lol", nil) verifierInformation:nil error:&error],
                  @"Invalid ML-DSA signature isn't checked if app has no ML-DSA key: %@", error);
    
    XCTAssertFalse([v verifyFileAtPath:_testFile signatures:createHybridSignatures(nil, _mlDsaSig, nil) verifierInformation:nil error:&error],
                   @"ML-DSA signature can't replace EdDSA signature: %@", error);
}

- (void)testVerifyFileWithInvalidMLDSAKey
{
    NSError *error = nil;
    
    SUPublicKeys *malformedKeys = [[SUPublicKeys alloc] initWithEd:_pubEdKey mlDsa:@"lol" dsa:nil];
    XCTAssertEqual(malformedKeys.mlDsaPubKeyStatus, SUSigningInputStatusInvalid);
    
    SUSignatureVerifier *malformedKeyVerifier = [[SUSignatureVerifier alloc] initWithPublicKeys:malformedKeys];
    XCTAssertFalse([malformedKeyVerifier verifyFileAtPath:_testFile signatures:createHybridSignatures(_edSig, _mlDsaSig, nil) verifierInformation:nil error:&error],
                   @"Fail if ML-DSA key is invalid: %@", error);
    
    SUPublicKeys *wrongLengthKeys = [[SUPublicKeys alloc] initWithEd:_pubEdKey mlDsa:[_pubMLDSAKey substringFromIndex:4] dsa:nil];
    XCTAssertEqual(wrongLengthKeys.mlDsaPubKeyStatus, SUSigningInputStatusInvalid);
    
    SUSignatureVerifier *wrongLengthKeyVerifier = [[SUSignatureVerifier alloc] initWithPublicKeys:wrongLengthKeys];
    XCTAssertFalse([wrongLengthKeyVerifier verifyFileAtPath:_testFile signatures:createHybridSignatures(_edSig, _mlDsaSig, nil) verifierInformation:nil error:&error],
                   @"Fail if ML-DSA key has the wrong length: %@", error);
}

- (void)testVerifyFileWithMLDSAKeyOnly
{
    NSError *error = nil;
    
    SUPublicKeys *mlDsaOnlyKeys = [[SUPublicKeys alloc] initWithEd:nil mlDsa:_pubMLDSAKey dsa:nil];
    XCTAssertEqual(mlDsaOnlyKeys.mlDsaPubKeyStatus, SUSigningInputStatusPresent);
    
    SUSignatureVerifier *v = [[SUSignatureVerifier alloc] initWithPublicKeys:mlDsaOnlyKeys];
    
    XCTAssertTrue([v verifyFileAtPath:_testFile signatures:createHybridSignatures(nil, _mlDsaSig, nil) verifierInformation:nil error:&error],
                  @"Pass with valid ML-DSA signature: %@", error);
    
    XCTAssertTrue([v verifyFileAtPath:_testFile signatures:createHybridSignatures(_wrongEdSig, _mlDsaSig, nil) verifierInformation:nil error:&error],
                  @"EdDSA signature isn't checked if app has no EdDSA key: %@", error);
    
    XCTAssertTrue([v verifyFileAtPath:_testFile signatures:createHybridSignatures(nil, _mlDsaSig, _sha512Digest) verifierInformation:nil error:&error],
                  @"Pass with valid ML-DSA signature and digest: %@", error);
    
    XCTAssertFalse([v verifyFileAtPath:_testFile signatures:createHybridSignatures(nil, _mlDsaSig, _sha512DigestOfOtherData) verifierInformation:nil error:&error],
                   @"Fail if digest doesn't match even if ML-DSA signature is good: %@", error);
    
    XCTAssertFalse([v verifyFileAtPath:_testFile signatures:createHybridSignatures(nil, _mlDsaSigOfOtherData, nil) verifierInformation:nil error:&error],
                   @"Fail if ML-DSA signature is for other data: %@", error);
    
    XCTAssertFalse([v verifyFileAtPath:_testFile signatures:createHybridSignatures(nil, _mlDsaSigFromOtherKey, nil) verifierInformation:nil error:&error],
                   @"Fail if ML-DSA signature is from another key: %@", error);
    
    XCTAssertFalse([v verifyFileAtPath:_testFile signatures:createHybridSignatures(nil, @"lol", nil) verifierInformation:nil error:&error],
                   @"Fail if ML-DSA signature is invalid: %@", error);
    
    XCTAssertFalse([v verifyFileAtPath:_testFile signatures:createHybridSignatures(_edSig, nil, _sha512Digest) verifierInformation:nil error:&error],
                   @"EdDSA signature and digest can't replace ML-DSA signature: %@", error);
    
    NSString *dsaKey = [NSString stringWithContentsOfFile:_pubDSAKeyFile encoding:NSASCIIStringEncoding error:nil];
    XCTAssertNotNil(dsaKey, @"Public key must be readable");
    
    SUSignatures *dsaSignatures = [[SUSignatures alloc] initWithEd:nil
                                                             mlDsa:nil
                                                      sha512Digest:nil
#if SPARKLE_BUILD_LEGACY_DSA_SUPPORT
                                                               dsa:@"MCwCFCIHCIYYkfZavNzTitTW5tlRp/k5AhQ40poFytqcVhIYdCxQznaXeJPJDQ=="
#endif
    ];
    
    SUPublicKeys *mlDsaAndDSAKeys = [[SUPublicKeys alloc] initWithEd:nil mlDsa:_pubMLDSAKey dsa:dsaKey];
    SUSignatureVerifier *mlDsaAndDSAKeyVerifier = [[SUSignatureVerifier alloc] initWithPublicKeys:mlDsaAndDSAKeys];
    XCTAssertFalse([mlDsaAndDSAKeyVerifier verifyFileAtPath:_testFile signatures:dsaSignatures verifierInformation:nil error:&error],
                   @"DSA signature can't replace ML-DSA signature: %@", error);
    
    SUPublicKeys *invalidMLDSAAndDSAKeys = [[SUPublicKeys alloc] initWithEd:nil mlDsa:@"lol" dsa:dsaKey];
    XCTAssertEqual(invalidMLDSAAndDSAKeys.mlDsaPubKeyStatus, SUSigningInputStatusInvalid);
    SUSignatureVerifier *invalidMLDSAAndDSAKeyVerifier = [[SUSignatureVerifier alloc] initWithPublicKeys:invalidMLDSAAndDSAKeys];
    XCTAssertFalse([invalidMLDSAAndDSAKeyVerifier verifyFileAtPath:_testFile signatures:dsaSignatures verifierInformation:nil error:&error],
                   @"Fail if ML-DSA key is invalid, even with a valid DSA signature: %@", error);
}

- (void)testVerifyFileWithSHA512Digest
{
    NSError *error = nil;
    
    SUPublicKeys *edOnlyKeys = [[SUPublicKeys alloc] initWithEd:_pubEdKey mlDsa:nil dsa:nil];
    SUSignatureVerifier *edOnlyVerifier = [[SUSignatureVerifier alloc] initWithPublicKeys:edOnlyKeys];
    
    XCTAssertTrue([edOnlyVerifier verifyFileAtPath:_testFile signatures:createHybridSignatures(_edSig, nil, _sha512Digest) verifierInformation:nil error:&error],
                  @"Pass with valid EdDSA signature and digest: %@", error);
    
    XCTAssertFalse([edOnlyVerifier verifyFileAtPath:_testFile signatures:createHybridSignatures(_edSig, nil, _sha512DigestOfOtherData) verifierInformation:nil error:&error],
                   @"Fail if digest doesn't match even if EdDSA signature is good: %@", error);
    
    XCTAssertFalse([edOnlyVerifier verifyFileAtPath:_testFile signatures:createHybridSignatures(_edSig, nil, @"lol") verifierInformation:nil error:&error],
                   @"Fail if digest is invalid: %@", error);
    
    XCTAssertFalse([edOnlyVerifier verifyFileAtPath:_testFile signatures:createHybridSignatures(nil, nil, _sha512Digest) verifierInformation:nil error:&error],
                   @"Digest can't replace EdDSA signature for updates: %@", error);
    
    SUPublicKeys *hybridKeys = [[SUPublicKeys alloc] initWithEd:_pubEdKey mlDsa:_pubMLDSAKey dsa:nil];
    SUSignatureVerifier *hybridVerifier = [[SUSignatureVerifier alloc] initWithPublicKeys:hybridKeys];
    
    XCTAssertTrue([hybridVerifier verifyFileAtPath:_testFile signatures:createHybridSignatures(_edSig, _mlDsaSig, _sha512Digest) verifierInformation:nil error:&error],
                  @"Pass with valid EdDSA and ML-DSA signatures and digest: %@", error);
    
    XCTAssertFalse([hybridVerifier verifyFileAtPath:_testFile signatures:createHybridSignatures(_edSig, _mlDsaSig, _sha512DigestOfOtherData) verifierInformation:nil error:&error],
                   @"Fail if digest doesn't match even if signatures are good: %@", error);
    
    XCTAssertFalse([hybridVerifier verifyFileAtPath:_testFile signatures:createHybridSignatures(_edSig, nil, _sha512Digest) verifierInformation:nil error:&error],
                   @"Digest can't replace ML-DSA signature for updates: %@", error);
}

- (void)testVerifyReleaseNotes
{
    NSData *testFileData = [NSData dataWithContentsOfFile:_testFile];
    XCTAssertNotNil(testFileData);
    
    NSError *error = nil;
    
    SUPublicKeys *hybridKeys = [[SUPublicKeys alloc] initWithEd:_pubEdKey mlDsa:_pubMLDSAKey dsa:nil];
    SUSignatureVerifier *hybridVerifier = [[SUSignatureVerifier alloc] initWithPublicKeys:hybridKeys];
    
    XCTAssertTrue([hybridVerifier verifyData:testFileData signatures:createHybridSignatures(nil, nil, _sha512Digest) fileKind:SUSignatureVerifierFileKindReleaseNotes verifierInformation:nil error:&error],
                  @"Pass with just a digest if app has ML-DSA key: %@", error);
    
    XCTAssertFalse([hybridVerifier verifyData:testFileData signatures:createHybridSignatures(nil, nil, _sha512DigestOfOtherData) fileKind:SUSignatureVerifierFileKindReleaseNotes verifierInformation:nil error:&error],
                   @"Fail if digest doesn't match: %@", error);
    
    XCTAssertFalse([hybridVerifier verifyData:testFileData signatures:createHybridSignatures(_edSig, nil, nil) fileKind:SUSignatureVerifierFileKindReleaseNotes verifierInformation:nil error:&error],
                   @"Digest must be present if app has ML-DSA key: %@", error);
    
    XCTAssertFalse([hybridVerifier verifyData:testFileData signatures:createHybridSignatures(_edSig, nil, _sha512DigestOfOtherData) fileKind:SUSignatureVerifierFileKindReleaseNotes verifierInformation:nil error:&error],
                   @"Fail if digest doesn't match even if EdDSA signature is good: %@", error);
    
    SUPublicKeys *edOnlyKeys = [[SUPublicKeys alloc] initWithEd:_pubEdKey mlDsa:nil dsa:nil];
    SUSignatureVerifier *edOnlyVerifier = [[SUSignatureVerifier alloc] initWithPublicKeys:edOnlyKeys];
    
    XCTAssertTrue([edOnlyVerifier verifyData:testFileData signatures:createHybridSignatures(nil, nil, _sha512Digest) fileKind:SUSignatureVerifierFileKindReleaseNotes verifierInformation:nil error:&error],
                  @"Pass with just a digest if app has EdDSA key: %@", error);
    
    XCTAssertTrue([edOnlyVerifier verifyData:testFileData signatures:createHybridSignatures(_edSig, nil, nil) fileKind:SUSignatureVerifierFileKindReleaseNotes verifierInformation:nil error:&error],
                  @"Pass with just an EdDSA signature if app has no ML-DSA key: %@", error);
    
    XCTAssertFalse([edOnlyVerifier verifyData:testFileData signatures:createHybridSignatures(nil, nil, nil) fileKind:SUSignatureVerifierFileKindReleaseNotes verifierInformation:nil error:&error],
                   @"Fail if neither digest nor EdDSA signature is present: %@", error);
}

@end
