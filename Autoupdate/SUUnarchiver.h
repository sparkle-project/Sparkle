//
//  SUUnarchiver.h
//  Sparkle
//
//  Created by Andy Matuschak on 3/16/06.
//  Copyright 2006 Andy Matuschak. All rights reserved.
//

#import <Foundation/Foundation.h>
#import "SUBinaryDeltaCommon.h"

NS_ASSUME_NONNULL_BEGIN

@protocol SUUnarchiverProtocol;

SPU_OBJC_DIRECT_MEMBERS @interface SUUnarchiver : NSObject

+ (nullable id <SUUnarchiverProtocol>)unarchiverForPath:(NSString *)path extractionDirectory:(NSString *)extractionDirectory extractionMountDirectory:(nullable NSString *)extractionMountDirectory updatingHostBundlePath:(nullable NSString *)hostPath minimumDeltaMajorVersion:(SUBinaryDeltaMajorVersion)minimumDeltaMajorVersion decryptionPassword:(nullable NSString *)decryptionPassword expectingInstallationType:(NSString *)installationType;

// Returns YES if unarchiving path can take advantage of an extraction mount directory being provided to -unarchiverForPath:extractionDirectory:extractionMountDirectory:updatingHostBundlePath:minimumDeltaMajorVersion:decryptionPassword:expectingInstallationType:
// Callers should provide an extraction mount directory when this returns YES
+ (BOOL)canUseExtractionMountDirectory:(NSString *)path;

@end

NS_ASSUME_NONNULL_END
