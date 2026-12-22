#import <Foundation/Foundation.h>
#import "MSModels.h"

@interface MSOAuth : NSObject
@property (nonatomic, copy) NSString *token;
@property (nonatomic, copy) NSString *username;
@end

/// 在线服务客户端，参照实现 server/server.py 协议与 Android / iOS Swift 版。
/// 所有网络方法为同步阻塞调用，必须在后台线程使用。
@interface MSOnlineService : NSObject
@property (nonatomic, readonly) NSString *server;
@property (nonatomic, readonly) NSString *token;
@property (nonatomic, readonly) NSString *username;
- (void)setServer:(NSString *)baseUrl;
- (void)setToken:(NSString *)t;
- (void)setUsername:(NSString *)u;
- (void)clearToken;
- (BOOL)isLoggedIn;
- (BOOL)isConfigured;
- (BOOL)testConnection:(NSError **)error;
- (MSOAuth *)login:(NSString *)user password:(NSString *)password error:(NSError **)error;
- (MSOAuth *)registerUser:(NSString *)user password:(NSString *)password error:(NSError **)error;
- (NSArray<MSOnlineTrack *> *)search:(NSString *)query error:(NSError **)error;
- (NSArray<MSOnlineTrack *> *)library:(NSError **)error;
- (NSString *)downloadTrack:(MSOnlineTrack *)track reuseCache:(BOOL)reuseCache error:(NSError **)error;
- (NSString *)lyricContentTrackId:(NSString *)trackId versionId:(NSString *)versionId;
- (NSArray<MSLyricVersion *> *)lyricVersions:(NSString *)trackId error:(NSError **)error;
- (BOOL)uploadLyrics:(NSString *)trackId content:(NSString *)content error:(NSError **)error;
- (NSInteger)likeLyrics:(NSString *)trackId versionId:(NSString *)versionId error:(NSError **)error;
- (BOOL)uploadTrackPath:(NSString *)path error:(NSError **)error;
- (NSString *)downloadArtwork:(MSOnlineTrack *)track;
@end
