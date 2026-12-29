//
//  SPUInstallationInputData.m
//  Sparkle
//
//  Created by Mayur Pawashe on 3/24/16.
//  Copyright © 2016 Sparkle Project. All rights reserved.
//

#import "SPUInstallationInputData.h"
#import "SUSignatures.h"

#include "AppKitPrevention.h"

static NSString *SURelaunchPathKey = @"SURelaunchPath";
static NSString *SUUpdateURLBookmarkDataKey = @"SUUpdateURLBookmarkData";
static NSString *SUSignaturesKey = @"SUSignatures";
static NSString *SUDecryptionPasswordKey = @"SUDecryptionPassword";
static NSString *SUExpectedVersionKey = @"SUExpectedVersion";
static NSString *SUExpectedContentLength = @"SUExpectedContentLength";

@implementation SPUInstallationInputData

@synthesize relaunchPath = _relaunchPath;
@synthesize updateURLBookmarkData = _updateURLBookmarkData;
@synthesize signatures = _signatures;
@synthesize decryptionPassword = _decryptionPassword;
@synthesize expectedVersion = _expectedVersion;
@synthesize expectedContentLength = _expectedContentLength;

- (instancetype)initWithRelaunchPath:(NSString *)relaunchPath updateURLBookmarkData:(NSData *)updateURLBookmarkData signatures:(SUSignatures * _Nullable)signatures decryptionPassword:(nullable NSString *)decryptionPassword expectedVersion:(nonnull NSString *)expectedVersion expectedContentLength:(uint64_t)expectedContentLength
{
    self = [super init];
    if (self != nil) {
        _relaunchPath = [relaunchPath copy];
        _updateURLBookmarkData = updateURLBookmarkData;
        
        _signatures = signatures;
        _decryptionPassword = [decryptionPassword copy];
        
        _expectedVersion = [expectedVersion copy];
        _expectedContentLength = expectedContentLength;
    }
    return self;
}

- (nullable instancetype)initWithCoder:(NSCoder *)decoder
{
    NSString *relaunchPath = [decoder decodeObjectOfClass:[NSString class] forKey:SURelaunchPathKey];
    if (relaunchPath == nil) {
        return nil;
    }
    
    NSData *updateURLBookmarkData = [decoder decodeObjectOfClass:[NSData class] forKey:SUUpdateURLBookmarkDataKey];
    if (updateURLBookmarkData == nil) {
        return nil;
    }
    
    SUSignatures *signatures = [decoder decodeObjectOfClass:[SUSignatures class] forKey:SUSignaturesKey];
    if (signatures == nil) {
        return nil;
    }
    
    NSString *decryptionPassword = [decoder decodeObjectOfClass:[NSString class] forKey:SUDecryptionPasswordKey];
    
    NSString *expectedVersion = [decoder decodeObjectOfClass:[NSString class] forKey:SUExpectedVersionKey];
    uint64_t expectedContentLength = (uint64_t)[decoder decodeInt64ForKey:SUExpectedContentLength];
    
    return [self initWithRelaunchPath:relaunchPath updateURLBookmarkData:updateURLBookmarkData signatures:signatures decryptionPassword:decryptionPassword expectedVersion:expectedVersion expectedContentLength:expectedContentLength];
}

- (void)encodeWithCoder:(NSCoder *)coder
{
    [coder encodeObject:_relaunchPath forKey:SURelaunchPathKey];
    [coder encodeObject:_updateURLBookmarkData forKey:SUUpdateURLBookmarkDataKey];
    [coder encodeObject:_signatures forKey:SUSignaturesKey];
    if (_decryptionPassword != nil) {
        [coder encodeObject:_decryptionPassword forKey:SUDecryptionPasswordKey];
    }
    if (_expectedVersion != nil) {
        [coder encodeObject:_expectedVersion forKey:SUExpectedVersionKey];
    }
    [coder encodeInt64:(int64_t)_expectedContentLength forKey:SUExpectedContentLength];
}

+ (BOOL)supportsSecureCoding
{
    return YES;
}

@end
