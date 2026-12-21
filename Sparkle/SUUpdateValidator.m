//
//  SUUpdateValidator.m
//  Sparkle
//
//  Created by Mayur Pawashe on 12/3/16.
//  Copyright © 2016 Sparkle Project. All rights reserved.
//

#import "SUUpdateValidator.h"
#import "SUSignatureVerifier.h"
#import "SUCodeSigningVerifier.h"
#import "SUInstaller.h"
#import "SUHost.h"
#import "SULog.h"
#import "SUSignatures.h"
#import "SUErrors.h"
#import "SPUVerifierInformation.h"


#include "AppKitPrevention.h"

@implementation SUUpdateValidator
{
    SUHost *_host;
    SUSignatures *_signatures;
    NSString *_downloadPath;
    SPUVerifierInformation *_verifierInformation;
    
    BOOL _prevalidatedSignature;
    BOOL _validatedDownloadUsingCodeSigning;
}

- (instancetype)initWithDownloadPath:(NSString *)downloadPath signatures:(SUSignatures *)signatures host:(SUHost *)host verifierInformation:(SPUVerifierInformation * _Nullable)verifierInformation
{
    self = [super init];
    if (self != nil) {
        _downloadPath = [downloadPath copy];
        _signatures = signatures;
        _host = host;
        _verifierInformation = verifierInformation;
    }
    return self;
}

- (BOOL)validateHostHasPublicKeys:(NSError * __autoreleasing *)error
{
    SUPublicKeys *publicKeys = _host.publicKeys;
    
    if (!publicKeys.hasAnyKeys) {
        if (error != NULL) {
            *error = [NSError errorWithDomain:SUSparkleErrorDomain code:SUInsufficientSigningError userInfo:@{ NSLocalizedDescriptionKey: @"Failed to validate update before unarchiving because no public key was found in the old app" }];
        }
        
        return NO;
    }
    
    return YES;
}

- (BOOL)validateDownloadPathWithFallbackOnCodeSigning:(BOOL)fallbackOnCodeSigning error:(NSError * __autoreleasing *)error
{
    SUPublicKeys *publicKeys = _host.publicKeys;
    SUSignatures *signatures = _signatures;

    NSError *dsaVerificationError = nil;
    if ([SUSignatureVerifier validatePath:_downloadPath withSignatures:signatures withPublicKeys:publicKeys verifierInformation:_verifierInformation error:&dsaVerificationError]) {
        _prevalidatedSignature = YES;
        return YES;
    }
    
    NSMutableArray<NSError *> *underlyingErrors = [[NSMutableArray alloc] init];
    if (dsaVerificationError != nil) {
        [underlyingErrors addObject:dsaVerificationError];
    }
    
    if (fallbackOnCodeSigning) {
        // Apple code signing verification isn't currently post-quantum safe. We may revisit this policy.
        if (publicKeys.mlDsaPubKeyStatus != SUSigningInputStatusAbsent) {
            NSError *fallbackUnavailableError = [NSError errorWithDomain:SUSparkleErrorDomain code:SUValidationError userInfo:@{ NSLocalizedDescriptionKey: @"Falling back to Apple code signing verification is unavailable because the old app uses an ML-DSA public key. The update archive must be signed with the keys that match the old app's public keys." }];
            SULog(SULogLevelError, @"Failed to validate update archive with Sparkle signing: %@. %@", dsaVerificationError, fallbackUnavailableError.localizedDescription);
            
            [underlyingErrors addObject:fallbackUnavailableError];
        } else {
            SULog(SULogLevelError, @"Failed to validate update archive with (Ed)DSA signing. Trying fallback with Apple notarized code signing verification: %@", dsaVerificationError);
            
            // (Ed)DSA validation failed + signed archives are required + regular app update
            // As fallback for key rotation, check if the archive is notarized with a team ID that matches the host
            NSError *codeSignError = nil;
            NSURL *downloadURL = [NSURL fileURLWithPath:_downloadPath isDirectory:NO];
            
            if (![SUCodeSigningVerifier codeSignatureIsNotarizedAtDownloadURL:downloadURL andMatchesTeamIDFromOldBundleURL:_host.bundle.bundleURL error:&codeSignError]) {
                SULog(SULogLevelError, @"Failed to validate update archive with notarized code signing fallback: %@", codeSignError);
                
                if (codeSignError != nil) {
                    [underlyingErrors addObject:codeSignError];
                }
            } else {
                _prevalidatedSignature = YES;
                _validatedDownloadUsingCodeSigning = YES;
                return YES;
            }
        }
    }
    
    if (error != NULL) {
        NSMutableDictionary<NSString *, id> *userInfo = [[NSMutableDictionary alloc] init];
        userInfo[NSLocalizedDescriptionKey] = [NSString stringWithFormat:@"Sparkle signing signature validation before unarchiving failed for update %@", _downloadPath];
        
        if (dsaVerificationError != nil) {
            // This is the primary error
            userInfo[NSUnderlyingErrorKey] = dsaVerificationError;
        }
        
        if (underlyingErrors.count > 1) {
            userInfo[NSMultipleUnderlyingErrorsKey] = [underlyingErrors copy];
        }
        
        *error = [NSError errorWithDomain:SUSparkleErrorDomain code:SUInstallationError userInfo:[userInfo copy]];
    }
    
    return NO;
}

- (BOOL)validateWithUpdateDirectory:(NSString *)updateDirectory error:(NSError * __autoreleasing *)error
{
    SUSignatures *signatures = _signatures;
    NSString *downloadPath = _downloadPath;
    SUHost *host = _host;

#if SPARKLE_BUILD_PACKAGE_SUPPORT
    BOOL isPackage = NO;
#endif

    // install source could point to a new bundle or a package
    NSString *installSource = [SUInstaller installSourcePathInUpdateFolder:updateDirectory forHost:host
#if SPARKLE_BUILD_PACKAGE_SUPPORT
                                                                 isPackage:&isPackage isGuided:NULL
#endif
    ];
    
    if (installSource == nil) {
        if (error != NULL) {
            *error = [NSError errorWithDomain:SUSparkleErrorDomain code:SUValidationError userInfo:@{ NSLocalizedDescriptionKey: @"No suitable install is found in the update. The update will be rejected." }];
        }
        return NO;
    }

    NSURL *installSourceURL = [NSURL fileURLWithPath:installSource];

    if (!_prevalidatedSignature) {
#if SPARKLE_BUILD_PACKAGE_SUPPORT
        // Check to see if we have a package or bundle to validate
        if (isPackage) {
            // If we get here, then the appcast installation type was lying to us.. This error will be caught later when starting the installer.
            // For package type updates, all we do is check if the Sparkle signing signature is valid
            NSError *innerError = nil;
            SUPublicKeys *publicKeys = host.publicKeys;
            BOOL validationCheckSuccess = [SUSignatureVerifier validatePath:downloadPath withSignatures:signatures withPublicKeys:publicKeys verifierInformation:_verifierInformation error:&innerError];
            if (!validationCheckSuccess) {
                if (error != NULL) {
                    *error = [NSError errorWithDomain:SUSparkleErrorDomain code:SUValidationError userInfo:@{ NSLocalizedDescriptionKey: @"Sparkle signing signature validation of the package failed. The update contains an installer package, and valid Sparkle signing signatures are mandatory for all installer packages. The update will be rejected. Sign the installer with a valid Sparkle signing key or use an .app bundle update instead.", NSUnderlyingErrorKey: innerError }];
                }
            }
            return validationCheckSuccess;
        } else
#endif
        {
            // For application bundle updates, we check both Sparkle signing and Apple code signing signatures
            return [self validateUpdateForHost:host downloadedToPath:downloadPath newBundleURL:installSourceURL signatures:signatures error:error];
        }
    }
#if SPARKLE_BUILD_PACKAGE_SUPPORT
    else if (isPackage) {
        // We already prevalidated the package and nothing else needs to be done
        return YES;
    }
#endif
    else
    {
        // We already validated the download archive
        // Let's check if the update passes Sparkle's basic update policy and that the update is properly signed
        // Currently, this case gets hit for binary delta updates and updates requiring SUVerifyUpdateBeforeExtraction
        
        NSBundle *newBundle = [NSBundle bundleWithURL:installSourceURL];
        SUHost *newHost = [[SUHost alloc] initWithBundle:newBundle];
        
        SUPublicKeys *publicKeys = host.publicKeys;
        // Leave out the new ML-DSA key if the old app doesn't use ML-DSA, because we may not have downloaded
        // the detached signature needed by the _validatedDownloadUsingCodeSigning check below.
        // If the old app does use ML-DSA, the key is needed to check that it isn't being removed.
        SUPublicKeys *newPublicKeys = [newHost publicKeysIncludingMLDSA:(publicKeys.mlDsaPubKeyStatus != SUSigningInputStatusAbsent)];
        
        BOOL oldHasAnyDSAKey = NO;
        BOOL newHasAnyDSAKey = NO;
        BOOL hostIsCodeSigned = NO;
        BOOL updateIsCodeSigned = NO;
        
        [self getHostIsCodeSigned:&hostIsCodeSigned updateIsCodeSigned:&updateIsCodeSigned hostHasAnyDSAKey:&oldHasAnyDSAKey updateHasAnyDSAKey:&newHasAnyDSAKey migratesDSAKeys:NULL hostPublicKeys:publicKeys updatePublicKeys:newPublicKeys hostBundleURL:host.bundle.bundleURL updateBundleURL:installSourceURL];
        
        if (![self passesBasicUpdatePolicyWithHostIsCodeSigned:hostIsCodeSigned updateIsCodeSigned:updateIsCodeSigned hostHasAnyDSAKey:oldHasAnyDSAKey updateHasAnyDSAKey:newHasAnyDSAKey hostMLDSAPubKeyStatus:publicKeys.mlDsaPubKeyStatus updateMLDSAPubKeyStatus:newPublicKeys.mlDsaPubKeyStatus error:error]) {
            return NO;
        }
        
        NSError *codeSigningInnerError = nil;
        if (updateIsCodeSigned && ![SUCodeSigningVerifier codeSignatureIsValidAtBundleURL:installSourceURL error:&codeSigningInnerError]) {
            if (error != NULL) {
                NSMutableDictionary *userInfo = [NSMutableDictionary dictionary];
                
                userInfo[NSLocalizedDescriptionKey] = @"The update archive is validly signed, but the app's Apple code signing signature is corrupted. The update will be rejected.";
                
                if (codeSigningInnerError != nil) {
                    userInfo[NSUnderlyingErrorKey] = codeSigningInnerError;
                }
                
                *error = [NSError errorWithDomain:SUSparkleErrorDomain code:SUValidationError userInfo:userInfo];
            }
            
            return NO;
        }
        
        if (_validatedDownloadUsingCodeSigning) {
            // Old Sparkle signing key failed on download archive, and Apple Code signing validation was used as a fallback (with SUVerifyUpdateBeforeExtraction set to YES),
            // which means the developer may be rotating keys.
            // So we must validate new Sparkle signing key with the new download.
            // This is a policy to ensure the next update can be updatable with the new Sparkle signing key (not a security measure).
            NSError *validateInnerError = nil;
            BOOL validationCheckSuccess = [SUSignatureVerifier validatePath:downloadPath withSignatures:signatures withPublicKeys:newPublicKeys verifierInformation:_verifierInformation error:&validateInnerError];
            if (!validationCheckSuccess) {
                if (error != NULL) {
                    NSMutableDictionary *userInfo = [NSMutableDictionary dictionary];
                    
                    userInfo[NSLocalizedDescriptionKey] = @"Sparkle signing signature validation failed after using Apple code signing to validate the update archive. The update has a public Sparkle signing key, but the public key shipped with the update doesn't match the signature. To prevent future problems, the update will be rejected.";
                    
                    if (validateInnerError != nil) {
                        userInfo[NSUnderlyingErrorKey] = validateInnerError;
                    }
                    
                    *error = [NSError errorWithDomain:SUSparkleErrorDomain code:SUValidationError userInfo:userInfo];
                }
                
                return NO;
            }
        }
        
        return YES;
    }
}

- (void)getHostIsCodeSigned:(BOOL *)outHostIsCodeSigned updateIsCodeSigned:(BOOL *)outUpdateIsCodeSigned hostHasAnyDSAKey:(BOOL *)outHostHasAnyDSAKey updateHasAnyDSAKey:(BOOL *)outUpdateHasAnyDSAKey migratesDSAKeys:(BOOL *)outMigratesDSAKeys hostPublicKeys:(SUPublicKeys *)hostPublicKeys updatePublicKeys:(SUPublicKeys *)updatePublicKeys hostBundleURL:(NSURL *)hostBundleURL updateBundleURL:(NSURL *)updateBundleURL SPU_OBJC_DIRECT
{
    BOOL oldHasLegacyDSAKey = hostPublicKeys.dsaPubKeyStatus != SUSigningInputStatusAbsent;
    BOOL oldHasEdDSAKey = hostPublicKeys.ed25519PubKeyStatus != SUSigningInputStatusAbsent;
    BOOL oldHasAnyDSAKey = oldHasLegacyDSAKey || oldHasEdDSAKey;
    if (outHostHasAnyDSAKey != NULL) {
        *outHostHasAnyDSAKey = oldHasAnyDSAKey;
    }
    
    BOOL newHasLegacyDSAKey = updatePublicKeys.dsaPubKeyStatus != SUSigningInputStatusAbsent;
    BOOL newHasEdDSAKey = updatePublicKeys.ed25519PubKeyStatus != SUSigningInputStatusAbsent;
    BOOL newHasAnyDSAKey = newHasLegacyDSAKey || newHasEdDSAKey;
    if (outUpdateHasAnyDSAKey != NULL) {
        *outUpdateHasAnyDSAKey = newHasAnyDSAKey;
    }
    
    BOOL migratesDSAKeys = oldHasLegacyDSAKey && !oldHasEdDSAKey && newHasEdDSAKey && !newHasLegacyDSAKey;
    if (outMigratesDSAKeys != NULL) {
        *outMigratesDSAKeys = migratesDSAKeys;
    }
    
    BOOL hostIsCodeSigned = [SUCodeSigningVerifier bundleAtURLIsCodeSigned:hostBundleURL];
    if (outHostIsCodeSigned != NULL) {
        *outHostIsCodeSigned = hostIsCodeSigned;
    }
    
    BOOL updateIsCodeSigned = [SUCodeSigningVerifier bundleAtURLIsCodeSigned:updateBundleURL];
    if (outUpdateIsCodeSigned != NULL) {
        *outUpdateIsCodeSigned = updateIsCodeSigned;
    }
}

// This is not essential for security, only a policy
- (BOOL)passesBasicUpdatePolicyWithHostIsCodeSigned:(BOOL)hostIsCodeSigned updateIsCodeSigned:(BOOL)updateIsCodeSigned hostHasAnyDSAKey:(BOOL)hostHasAnyDSAKey updateHasAnyDSAKey:(BOOL)updateHasAnyDSAKey hostMLDSAPubKeyStatus:(SUSigningInputStatus)hostMLDSAPubKeyStatus updateMLDSAPubKeyStatus:(SUSigningInputStatus)updateMLDSAPubKeyStatus error:(NSError * __autoreleasing *)error SPU_OBJC_DIRECT
{
    // Don't allow removal of (Ed)DSA keys, unless the ML-DSA key is kept
    if (hostHasAnyDSAKey && !updateHasAnyDSAKey && (hostMLDSAPubKeyStatus == SUSigningInputStatusAbsent || updateMLDSAPubKeyStatus != SUSigningInputStatusPresent)) {
        if (error != NULL) {
            *error = [NSError errorWithDomain:SUSparkleErrorDomain code:SUValidationError userInfo:@{ NSLocalizedDescriptionKey: @"A public Sparkle signing key was found in the old bundle but no public Sparkle signing key was found in the new update. Sparkle only supports rotation, but not removal of Sparkle signing keys. Please add a Sparkle signing key to the new app." }];
        }
        return NO;
    }
    
    if (hostMLDSAPubKeyStatus != SUSigningInputStatusAbsent && updateMLDSAPubKeyStatus != SUSigningInputStatusPresent) {
        if (error != NULL) {
            *error = [NSError errorWithDomain:SUSparkleErrorDomain code:SUValidationError userInfo:@{ NSLocalizedDescriptionKey: @"A public ML-DSA key was found in the old bundle but no valid public ML-DSA key was found in the new update. Sparkle only supports rotation, but not removal of ML-DSA keys. Please add a valid ML-DSA key to the new app." }];
        }
        return NO;
    }
    
    // Don't allow removal of code signing
    if (hostIsCodeSigned && !updateIsCodeSigned) {
        if (error != NULL) {
            if (hostHasAnyDSAKey) {
                *error = [NSError errorWithDomain:SUSparkleErrorDomain code:SUValidationError userInfo:@{ NSLocalizedDescriptionKey: @"The old bundle is code signed but the update is not code signed. Sparkle only supports rotation, but not removal of Apple Code Signing identity. Please code sign the new app. If no Apple Code Signing certificate is available, adhoc signing can be used at minimum." }];
            } else {
                *error = [NSError errorWithDomain:SUSparkleErrorDomain code:SUValidationError userInfo:@{ NSLocalizedDescriptionKey: @"The old bundle is code signed but the update is not code signed. Please code sign the new app with the same signing identity." }];
            }
        }
        return NO;
    }
    
    return YES;
}

/**
 * If the update is a bundle, then it must meet any one of:
 *
 *  * old and new Ed(DSA) public keys are the same and valid (it allows change of Code Signing identity), or
 *
 *  * old and new Code Signing identity are the same and valid
 *
 *  This validation path isn't supported for ML-DSA because old apps with an ML-DSA key are always validated before extraction
 */
- (BOOL)validateUpdateForHost:(SUHost *)host downloadedToPath:(NSString *)downloadedPath newBundleURL:(NSURL *)newBundleURL signatures:(SUSignatures *)signatures error:(NSError * __autoreleasing *)error SPU_OBJC_DIRECT
{
    NSBundle *newBundle = [NSBundle bundleWithURL:newBundleURL];
    if (newBundle == nil) {
        if (error != NULL) {
            *error = [NSError errorWithDomain:SUSparkleErrorDomain code:SUValidationError userInfo:@{ NSLocalizedDescriptionKey: @"No suitable bundle is found in the update. The update will be rejected." }];
        }
        return NO;
    }

    SUPublicKeys *publicKeys = host.publicKeys;

    SUHost *newHost = [[SUHost alloc] initWithBundle:newBundle];
    // Through this validation path, the old app cannot contain an ML-DSA public key
    // So validation must be done without ML-DSA for the public keys in the new update
    // If the old app doesn't use ML-DSA we may not have downloaded the detached signature to validate.
    SUPublicKeys *newPublicKeys = [newHost publicKeysIncludingMLDSA:NO];
    
    _verifierInformation.actualVersion = newHost.version;
    
    BOOL oldHasAnyDSAKey = NO;
    BOOL newHasAnyDSAKey = NO;
    BOOL migratesDSAKeys = NO;
    BOOL hostIsCodeSigned = NO;
    BOOL updateIsCodeSigned = NO;
    
    [self getHostIsCodeSigned:&hostIsCodeSigned updateIsCodeSigned:&updateIsCodeSigned hostHasAnyDSAKey:&oldHasAnyDSAKey updateHasAnyDSAKey:&newHasAnyDSAKey migratesDSAKeys:&migratesDSAKeys hostPublicKeys:publicKeys updatePublicKeys:newPublicKeys hostBundleURL:host.bundle.bundleURL updateBundleURL:newHost.bundle.bundleURL];
    
    if (![self passesBasicUpdatePolicyWithHostIsCodeSigned:hostIsCodeSigned updateIsCodeSigned:updateIsCodeSigned hostHasAnyDSAKey:oldHasAnyDSAKey updateHasAnyDSAKey:newHasAnyDSAKey hostMLDSAPubKeyStatus:publicKeys.mlDsaPubKeyStatus updateMLDSAPubKeyStatus:newPublicKeys.mlDsaPubKeyStatus error:error]) {
        return NO;
    }

    // Security-critical part starts here
    BOOL passedDSACheck = NO;
    BOOL passedCodeSigning = NO;

    NSError *dsaError = nil;
    if (oldHasAnyDSAKey) {
        // it's critical to check against the old public key, rather than the new key
        passedDSACheck = [SUSignatureVerifier validatePath:downloadedPath withSignatures:signatures withPublicKeys:publicKeys verifierInformation:_verifierInformation error:&dsaError];
    }

    NSError *codeSignedError = nil;
    if (hostIsCodeSigned) {
        passedCodeSigning = [SUCodeSigningVerifier codeSignatureIsValidAtBundleURL:newHost.bundle.bundleURL andMatchesSignatureAtBundleURL:host.bundle.bundleURL error:&codeSignedError];
    }
    
    // If code signing passes, and the new DSA key differs from the old, the check ensures that the app author has correctly used DSA keys for the new update, so the app will be updateable in the next version.
    // Code signing passing ensures the new DSA key can also be trusted for validating the archive.
    // If code signing doesn't pass, DSA validation failing will be an error either way.
    if (!passedDSACheck && newHasAnyDSAKey) {
        NSError *innerError = nil;
        if (![SUSignatureVerifier validatePath:downloadedPath withSignatures:signatures withPublicKeys:newPublicKeys verifierInformation:_verifierInformation error:&innerError]) {
            if (error != NULL) {
                *error = [NSError errorWithDomain:SUSparkleErrorDomain code:SUValidationError userInfo:@{ NSLocalizedDescriptionKey: @"The update has a public (Ed)DSA key, but the public key shipped with the update doesn't match the signature. To prevent future problems, the update will be rejected.", NSUnderlyingErrorKey: innerError }];
            }
            return NO;
        }
    }
    // End of security-critical part

    // If the new update is code signed but it's not validly code signed, we reject it
    NSError *innerError = nil;
    if (passedDSACheck && updateIsCodeSigned && !passedCodeSigning && ![SUCodeSigningVerifier codeSignatureIsValidAtBundleURL:newHost.bundle.bundleURL error:&innerError]) {
        if (error != NULL) {
            *error = [NSError errorWithDomain:SUSparkleErrorDomain code:SUValidationError userInfo:@{ NSLocalizedDescriptionKey: @"The update archive has a valid (Ed)DSA signature, but the app is also signed with Code Signing, which is corrupted. The update will be rejected.", NSUnderlyingErrorKey: innerError }];
        }
        return NO;
    }

    // Either DSA must be valid, or Apple Code Signing must be valid.
    // We allow failure of one of them, because this allows key rotation without breaking chain of trust.
    if (passedDSACheck || passedCodeSigning) {
        return YES;
    }

    // Now this just explains the failure

    NSString *dsaStatus;
    if (migratesDSAKeys) {
        dsaStatus = @"migrates to new EdDSA keys without keeping the old DSA key for transition";
    } else if (newHasAnyDSAKey) {
        dsaStatus = @"has a new (Ed)DSA key that doesn't match the previous one";
    } else if (oldHasAnyDSAKey) {
        dsaStatus = @"removes the (Ed)DSA key";
    } else {
        dsaStatus = @"isn't signed with an EdDSA key";
    }

    if (!hostIsCodeSigned || !updateIsCodeSigned) {
        NSString *acsStatus = !hostIsCodeSigned ? @"old app hasn't been signed with app Code Signing" : @"new app isn't signed with app Code Signing";
        
        if (error != NULL) {
            NSMutableDictionary *userInfo = [NSMutableDictionary dictionary];
            userInfo[NSLocalizedDescriptionKey] = [NSString stringWithFormat:@"The update archive %@, and the %@. At least one method of signature verification must be valid. The update will be rejected.", dsaStatus, acsStatus];
            
            if (dsaError != nil) {
                userInfo[NSUnderlyingErrorKey] = dsaError;
            }
            
            *error = [NSError errorWithDomain:SUSparkleErrorDomain code:SUValidationError userInfo:[userInfo copy]];
        }
    } else {
        if (error != NULL) {
            NSMutableDictionary *userInfo = [NSMutableDictionary dictionary];
            userInfo[NSLocalizedDescriptionKey] = [NSString stringWithFormat:@"The update archive %@, and the app is signed with a new Code Signing identity that doesn't match code signing of the original app. At least one method of signature verification must be valid. The update will be rejected.", dsaStatus];
            
            if (codeSignedError != nil) {
                userInfo[NSUnderlyingErrorKey] = codeSignedError;
            }
            
            *error = [NSError errorWithDomain:SUSparkleErrorDomain code:SUValidationError userInfo:[userInfo copy]];
        }
    }

    return NO;
}

@end
