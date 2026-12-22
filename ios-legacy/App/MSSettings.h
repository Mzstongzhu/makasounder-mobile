#import <Foundation/Foundation.h>
#import "MSModels.h"

/// 设置持久化：NSUserDefaults，键名与参考实现 settings.ini / Android 版一致。
@interface MSSettings : NSObject

+ (instancetype)shared;

@property (nonatomic, assign) NSInteger volumePercent;
@property (nonatomic, assign) BOOL snapEnabled;
@property (nonatomic, assign) BOOL peekOnHover;
@property (nonatomic, assign) BOOL doubleClickFloat;
@property (nonatomic, assign) BOOL hasFloatPos;
@property (nonatomic, assign) double floatX;
@property (nonatomic, assign) double floatY;
@property (nonatomic, assign) BOOL floatCompact;
@property (nonatomic, copy) NSString *lastDir;
@property (nonatomic, copy) NSString *serverUrl;
@property (nonatomic, copy) NSString *serverToken;
@property (nonatomic, copy) NSString *serverUser;
@property (nonatomic, assign) NSInteger playMode;
@property (nonatomic, assign) NSInteger sortMode;

- (void)savePlaylist:(NSArray<MSTrack *> *)tracks;
- (NSArray<MSTrack *> *)loadPlaylist;
@end
