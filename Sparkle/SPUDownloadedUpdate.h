//
//  SPUDownloadedUpdate.h
//  Sparkle
//
//  Created by Mayur Pawashe on 1/8/17.
//  Copyright © 2017 Sparkle Project. All rights reserved.
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@class SUAppcastItem, SUSignatures;

SPU_OBJC_DIRECT_MEMBERS @interface SPUDownloadedUpdate : NSObject

- (instancetype)initWithAppcastItem:(SUAppcastItem *)updateItem secondaryAppcastItem:(SUAppcastItem * _Nullable)secondaryItem signatures:(SUSignatures * _Nullable)signatures downloadBookmarkData:(NSData *)downloadBookmarkData downloadToken:(NSString *)downloadToken;

@property (nonatomic, readonly) SUAppcastItem *updateItem;
@property (nonatomic, readonly, nullable) SUAppcastItem *secondaryUpdateItem;
@property (nonatomic, readonly, nullable) SUSignatures *signatures;

@property (nonatomic, readonly) NSData *downloadBookmarkData;
@property (nonatomic, readonly) NSString *downloadToken;

@end

NS_ASSUME_NONNULL_END
