#import "MSSettings.h"
#import "MSUtilities.h"

@implementation MSSettings
+ (instancetype)shared {
    static MSSettings *obj = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ obj = [[MSSettings alloc] init]; });
    return obj;
}
- (NSUserDefaults *)d { return [NSUserDefaults standardUserDefaults]; }

- (NSInteger)intValue:(NSString *)key def:(NSInteger)def {
    if (![[self d] objectForKey:key]) return def;
    return [[self d] integerForKey:key];
}
- (BOOL)boolValue:(NSString *)key def:(BOOL)def {
    if (![[self d] objectForKey:key]) return def;
    return [[self d] boolForKey:key];
}
- (double)doubleValue:(NSString *)key def:(double)def {
    if (![[self d] objectForKey:key]) return def;
    return [[self d] doubleForKey:key];
}

- (NSInteger)volumePercent {
    NSInteger v = [self intValue:@"volume" def:80];
    return MIN(100, MAX(0, v));
}
- (void)setVolumePercent:(NSInteger)v {
    [[self d] setInteger:MIN(100, MAX(0, v)) forKey:@"volume"];
}
- (BOOL)snapEnabled { return [self boolValue:@"snap" def:YES]; }
- (void)setSnapEnabled:(BOOL)v { [[self d] setBool:v forKey:@"snap"]; }
- (BOOL)peekOnHover { return [self boolValue:@"peek" def:YES]; }
- (void)setPeekOnHover:(BOOL)v { [[self d] setBool:v forKey:@"peek"]; }
- (BOOL)doubleClickFloat { return [self boolValue:@"double_click_float" def:NO]; }
- (void)setDoubleClickFloat:(BOOL)v { [[self d] setBool:v forKey:@"double_click_float"]; }
- (BOOL)hasFloatPos { return [self boolValue:@"has_float_pos" def:NO]; }
- (void)setHasFloatPos:(BOOL)v { [[self d] setBool:v forKey:@"has_float_pos"]; }
- (double)floatX { return [self doubleValue:@"float_x" def:16]; }
- (void)setFloatX:(double)v { [[self d] setDouble:v forKey:@"float_x"]; }
- (double)floatY { return [self doubleValue:@"float_y" def:120]; }
- (void)setFloatY:(double)v { [[self d] setDouble:v forKey:@"float_y"]; }
- (BOOL)floatCompact { return [self boolValue:@"float_compact" def:YES]; }
- (void)setFloatCompact:(BOOL)v { [[self d] setBool:v forKey:@"float_compact"]; }
- (NSString *)lastDir { return [[self d] stringForKey:@"last_dir"] ?: @""; }
- (void)setLastDir:(NSString *)v { [[self d] setObject:(v ?: @"") forKey:@"last_dir"]; }
- (NSString *)serverUrl { return [[self d] stringForKey:@"server_url"] ?: @""; }
- (void)setServerUrl:(NSString *)v { [[self d] setObject:(v ?: @"") forKey:@"server_url"]; }
- (NSString *)serverToken { return [[self d] stringForKey:@"server_token"] ?: @""; }
- (void)setServerToken:(NSString *)v { [[self d] setObject:(v ?: @"") forKey:@"server_token"]; }
- (NSString *)serverUser { return [[self d] stringForKey:@"server_user"] ?: @""; }
- (void)setServerUser:(NSString *)v { [[self d] setObject:(v ?: @"") forKey:@"server_user"]; }
- (NSInteger)playMode {
    NSInteger v = [self intValue:@"play_mode" def:0];
    return MIN(3, MAX(0, v));
}
- (void)setPlayMode:(NSInteger)v { [[self d] setInteger:MIN(3, MAX(0, v)) forKey:@"play_mode"]; }
- (NSInteger)sortMode {
    NSInteger v = [self intValue:@"sort_mode" def:0];
    return MIN(2, MAX(0, v));
}
- (void)setSortMode:(NSInteger)v { [[self d] setInteger:MIN(2, MAX(0, v)) forKey:@"sort_mode"]; }

- (NSString *)playlistPath {
    return [MSDocumentsDir() stringByAppendingPathComponent:@"playlist.json"];
}
- (void)savePlaylist:(NSArray<MSTrack *> *)tracks {
    NSMutableArray *arr = [NSMutableArray array];
    for (MSTrack *t in tracks) [arr addObject:[t dictionary]];
    NSData *data = [NSJSONSerialization dataWithJSONObject:arr options:0 error:NULL];
    if (data) [data writeToFile:[self playlistPath] atomically:YES];
}
- (NSArray<MSTrack *> *)loadPlaylist {
    NSData *data = [NSData dataWithContentsOfFile:[self playlistPath]];
    if (!data) return @[];
    id obj = [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL];
    if (![obj isKindOfClass:[NSArray class]]) return @[];
    NSMutableArray *out = [NSMutableArray array];
    for (id item in (NSArray *)obj) {
        if ([item isKindOfClass:[NSDictionary class]]) {
            [out addObject:[MSTrack fromDictionary:item]];
        }
    }
    return out;
}
@end
