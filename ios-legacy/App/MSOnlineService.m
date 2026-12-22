#import "MSOnlineService.h"
#import "MSUtilities.h"

@implementation MSOAuth
@end

@implementation MSOnlineService {
    NSURLSession *_session;
    NSString *_server;
    NSString *_token;
    NSString *_username;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        NSURLSessionConfiguration *cfg = [NSURLSessionConfiguration defaultSessionConfiguration];
        cfg.timeoutIntervalForRequest = 15.0;
        cfg.timeoutIntervalForResource = 120.0;
        cfg.requestCachePolicy = NSURLRequestReloadIgnoringLocalCacheData;
        cfg.HTTPCookieStorage = nil;
        cfg.HTTPShouldSetCookies = NO;
        _session = [NSURLSession sessionWithConfiguration:cfg];
        _server = @""; _token = @""; _username = @"";
    }
    return self;
}

- (NSString *)server { return _server ?: @""; }
- (NSString *)token { return _token ?: @""; }
- (NSString *)username { return _username ?: @""; }
- (void)setServer:(NSString *)baseUrl {
    _server = [MSTrim(baseUrl) copy] ?: @"";
    _token = @""; _username = @"";
}
- (void)setToken:(NSString *)t { _token = [t copy] ?: @""; }
- (void)setUsername:(NSString *)u { _username = [u copy] ?: @""; }
- (void)clearToken { _token = @""; _username = @""; }
- (BOOL)isLoggedIn { return [_token length] > 0; }
- (BOOL)isConfigured { return [_server length] > 0; }

- (NSString *)absoluteUrl:(NSString *)path {
    if ([path hasPrefix:@"http://"] || [path hasPrefix:@"https://"]) return path;
    NSString *base = _server ?: @"";
    while ([base hasSuffix:@"/"] && [base length] > 0) base = [base substringToIndex:[base length] - 1];
    NSString *p = path ?: @"";
    if (![p hasPrefix:@"/"]) p = [@"/" stringByAppendingString:p];
    return [base stringByAppendingString:p];
}

- (NSMutableURLRequest *)makeRequest:(NSString *)path method:(NSString *)method error:(NSError **)error {
    if ([_server length] == 0 && ![path hasPrefix:@"http"]) {
        if (error) *error = MSMakeError(@"未配置服务器地址");
        return nil;
    }
    NSURL *url = [NSURL URLWithString:[self absoluteUrl:path]];
    if (!url) {
        if (error) *error = MSMakeError(@"服务器地址无效");
        return nil;
    }
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:url];
    req.HTTPMethod = method;
    req.timeoutInterval = 15.0;
    req.cachePolicy = NSURLRequestReloadIgnoringLocalCacheData;
    [req setValue:@"MAKASOUNDER-Mobile/1.0" forHTTPHeaderField:@"User-Agent"];
    if ([_token length] > 0) {
        [req setValue:[@"Bearer " stringByAppendingString:_token] forHTTPHeaderField:@"Authorization"];
    }
    return req;
}

- (NSData *)sendRequest:(NSURLRequest *)request status:(NSInteger *)outStatus error:(NSError **)error {
    __block NSInteger status = 0;
    __block NSData *body = nil;
    __block NSError *failure = nil;
    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    NSURLSessionDataTask *task = [_session dataTaskWithRequest:request
        completionHandler:^(NSData *data, NSURLResponse *response, NSError *err) {
            if ([response isKindOfClass:[NSHTTPURLResponse class]]) {
                status = [(NSHTTPURLResponse *)response statusCode];
            }
            body = data ?: [NSData data];
            failure = err;
            dispatch_semaphore_signal(sem);
        }];
    [task resume];
    dispatch_semaphore_wait(sem, DISPATCH_TIME_FOREVER);
    if (outStatus) *outStatus = status;
    if (failure) {
        if (error) *error = MSMakeError(failure.localizedDescription ?: @"网络请求失败");
        return nil;
    }
    return body ?: [NSData data];
}

- (NSString *)errorMessageStatus:(NSInteger)status body:(NSData *)body {
    if (body) {
        id obj = [NSJSONSerialization JSONObjectWithData:body options:0 error:NULL];
        if ([obj isKindOfClass:[NSDictionary class]]) {
            NSString *msg = MSStr(((NSDictionary *)obj)[@"error"]);
            if ([msg length] > 0) return msg;
        }
    }
    return [NSString stringWithFormat:@"HTTP %ld", (long)status];
}

- (NSData *)requestPath:(NSString *)path method:(NSString *)method
               bodyData:(NSData *)bodyData contentType:(NSString *)contentType
            extraHeader:(NSString *)extraHeader extraValue:(NSString *)extraValue
                  error:(NSError **)error {
    NSMutableURLRequest *req = [self makeRequest:path method:method error:error];
    if (!req) return nil;
    if (bodyData) {
        req.HTTPBody = bodyData;
        if (contentType) [req setValue:contentType forHTTPHeaderField:@"Content-Type"];
    }
    if (extraHeader && extraValue) [req setValue:extraValue forHTTPHeaderField:extraHeader];
    NSInteger status = 0;
    NSError *sendErr = nil;
    NSData *data = [self sendRequest:req status:&status error:&sendErr];
    if (!data) {
        if (error) *error = sendErr;
        return nil;
    }
    if (status < 200 || status >= 300) {
        if (error) *error = MSMakeError([self errorMessageStatus:status body:data]);
        return nil;
    }
    return data;
}

- (NSData *)postJson:(NSString *)path payload:(NSDictionary *)payload error:(NSError **)error {
    NSData *body = [NSJSONSerialization dataWithJSONObject:payload options:0 error:NULL];
    if (!body) {
        if (error) *error = MSMakeError(@"请求序列化失败");
        return nil;
    }
    return [self requestPath:path method:@"POST" bodyData:body
                 contentType:@"application/json; charset=utf-8"
                 extraHeader:nil extraValue:nil error:error];
}

- (NSDictionary *)jsonObject:(NSData *)data {
    if (!data) return @{};
    id obj = [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL];
    return [obj isKindOfClass:[NSDictionary class]] ? obj : @{};
}
- (NSArray *)jsonArray:(NSData *)data {
    if (!data) return @[];
    id obj = [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL];
    return [obj isKindOfClass:[NSArray class]] ? obj : @[];
}

- (BOOL)testConnection:(NSError **)error {
    return [self requestPath:@"/api/ping" method:@"GET" bodyData:nil contentType:nil
                 extraHeader:nil extraValue:nil error:error] != nil;
}

- (MSOAuth *)login:(NSString *)user password:(NSString *)password error:(NSError **)error {
    NSData *data = [self postJson:@"/api/login" payload:@{@"username": user ?: @"", @"password": password ?: @""} error:error];
    if (!data) return nil;
    NSDictionary *json = [self jsonObject:data];
    NSString *authToken = MSStr(json[@"token"]);
    NSString *name = MSStr(json[@"username"]);
    if ([authToken length] == 0) {
        if (error) *error = MSMakeError(@"服务器未返回 token");
        return nil;
    }
    if ([name length] == 0) name = user ?: @"";
    _token = [authToken copy];
    _username = [name copy];
    MSOAuth *a = [[MSOAuth alloc] init];
    a.token = authToken;
    a.username = name;
    return a;
}

- (MSOAuth *)registerUser:(NSString *)user password:(NSString *)password error:(NSError **)error {
    if (![self postJson:@"/api/register" payload:@{@"username": user ?: @"", @"password": password ?: @""} error:error]) return nil;
    return [self login:user password:password error:error];
}

- (NSArray<MSOnlineTrack *> *)parseTracks:(NSData *)data {
    NSMutableArray *out = [NSMutableArray array];
    for (id item in [self jsonArray:data]) {
        MSOnlineTrack *t = [MSOnlineTrack fromDictionary:item];
        if (t) [out addObject:t];
    }
    return out;
}

- (NSArray<MSOnlineTrack *> *)search:(NSString *)query error:(NSError **)error {
    if ([query length] == 0) return @[];
    NSData *data = [self requestPath:[@"/api/search?q=" stringByAppendingString:MSURLEncode(query)]
                              method:@"GET" bodyData:nil contentType:nil extraHeader:nil extraValue:nil error:error];
    return data ? [self parseTracks:data] : nil;
}

- (NSArray<MSOnlineTrack *> *)library:(NSError **)error {
    NSData *data = [self requestPath:@"/api/search?q=" method:@"GET" bodyData:nil contentType:nil
                         extraHeader:nil extraValue:nil error:error];
    return data ? [self parseTracks:data] : nil;
}

- (NSString *)sanitizeFileName:(NSString *)name {
    NSMutableString *out = [NSMutableString string];
    NSCharacterSet *bad = [NSCharacterSet characterSetWithCharactersInString:@"\\/:*?\"<>|"];
    NSUInteger n = [name length];
    for (NSUInteger i = 0; i < n; i++) {
        unichar c = [name characterAtIndex:i];
        if ([bad characterIsMember:c]) [out appendString:@"_"];
        else [out appendFormat:@"%C", c];
        if ([out length] >= 80) break;
    }
    return out;
}
- (NSString *)normalizedExt:(NSString *)ext {
    NSString *e = [(ext ?: @"") lowercaseString];
    if ([e length] == 0) e = @".mp3";
    if (![e hasPrefix:@"."]) e = [@"." stringByAppendingString:e];
    return e;
}

- (NSString *)downloadTrack:(MSOnlineTrack *)track reuseCache:(BOOL)reuseCache error:(NSError **)error {
    if ([track.downloadUrl length] == 0) {
        if (error) *error = MSMakeError(@"该曲目没有可下载的地址");
        return nil;
    }
    NSString *cacheDir = MSOnlineCacheDir();
    NSString *baseName = [self sanitizeFileName:([track.title length] > 0 ? track.title : track.trackId)];
    NSString *ext = [self normalizedExt:track.ext];
    NSString *save = [cacheDir stringByAppendingPathComponent:
                      [NSString stringWithFormat:@"%@_%@%@", baseName, track.trackId, ext]];
    if (reuseCache) {
        NSDictionary *attrs = [[NSFileManager defaultManager] attributesOfItemAtPath:save error:NULL];
        if (attrs && [attrs[NSFileSize] longLongValue] > 0) return save;
    } else {
        long long ms = (long long)([[NSDate date] timeIntervalSince1970] * 1000.0);
        save = [cacheDir stringByAppendingPathComponent:
                [NSString stringWithFormat:@"%@_%@_p1_%llx%@", baseName, track.trackId, ms, ext]];
    }
    NSMutableURLRequest *req = [self makeRequest:track.downloadUrl method:@"GET" error:error];
    if (!req) return nil;
    NSInteger status = 0;
    NSError *sendErr = nil;
    NSData *data = [self sendRequest:req status:&status error:&sendErr];
    if (!data) {
        if (error) *error = sendErr;
        return nil;
    }
    if (status < 200 || status >= 300) {
        if (error) *error = MSMakeError([NSString stringWithFormat:@"HTTP %ld", (long)status]);
        return nil;
    }
    NSString *tmp = [cacheDir stringByAppendingPathComponent:
                     [NSString stringWithFormat:@"mks_dl_%@.tmp", [[NSUUID UUID] UUIDString]]];
    if (![data writeToFile:tmp atomically:YES]) {
        if (error) *error = MSMakeError(@"无法写入缓存");
        return nil;
    }
    NSFileManager *fm = [NSFileManager defaultManager];
    if ([fm fileExistsAtPath:save]) [fm removeItemAtPath:save error:NULL];
    if (![fm moveItemAtPath:tmp toPath:save error:NULL]) {
        [fm removeItemAtPath:tmp error:NULL];
        if (error) *error = MSMakeError(@"无法写入缓存");
        return nil;
    }
    return save;
}

- (NSString *)lyricContentTrackId:(NSString *)trackId versionId:(NSString *)versionId {
    NSString *path = [versionId length] == 0
        ? [@"/api/lyrics/" stringByAppendingString:trackId ?: @""]
        : [NSString stringWithFormat:@"/api/lyrics/%@/v/%@", trackId, versionId];
    NSError *err = nil;
    NSMutableURLRequest *req = [self makeRequest:path method:@"GET" error:&err];
    if (!req) return @"";
    NSInteger status = 0;
    NSData *data = [self sendRequest:req status:&status error:&err];
    if (!data || status < 200 || status >= 300) return @"";
    NSString *s = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    return s ?: MSDecodeText(data);
}

- (NSString *)downloadLyrics:(MSOnlineTrack *)track {
    if (!track.hasLyrics) return @"";
    return [self lyricContentTrackId:track.trackId versionId:@""];
}

- (NSArray<MSLyricVersion *> *)lyricVersions:(NSString *)trackId error:(NSError **)error {
    NSData *data = [self requestPath:[NSString stringWithFormat:@"/api/lyrics/%@/versions", trackId]
                              method:@"GET" bodyData:nil contentType:nil extraHeader:nil extraValue:nil error:error];
    if (!data) return nil;
    NSMutableArray *out = [NSMutableArray array];
    for (id item in [self jsonArray:data]) [out addObject:[MSLyricVersion fromDictionary:item]];
    return out;
}

- (BOOL)uploadLyrics:(NSString *)trackId content:(NSString *)content error:(NSError **)error {
    return [self postJson:@"/api/lyrics/upload" payload:@{@"track": trackId ?: @"", @"content": content ?: @""} error:error] != nil;
}

- (NSInteger)likeLyrics:(NSString *)trackId versionId:(NSString *)versionId error:(NSError **)error {
    NSData *data = [self postJson:@"/api/lyrics/like" payload:@{@"track": trackId ?: @"", @"version": versionId ?: @""} error:error];
    if (!data) return 0;
    return (NSInteger)MSNum([self jsonObject:data][@"likes"]);
}

- (BOOL)uploadTrackPath:(NSString *)path error:(NSError **)error {
    BOOL isDir = NO;
    if (!path || ![[NSFileManager defaultManager] fileExistsAtPath:path isDirectory:&isDir] || isDir) {
        if (error) *error = MSMakeError(@"无法读取文件");
        return NO;
    }
    NSDictionary *attrs = [[NSFileManager defaultManager] attributesOfItemAtPath:path error:NULL];
    long long size = [attrs[NSFileSize] longLongValue];
    if (size > 512LL * 1024 * 1024) {
        if (error) *error = MSMakeError(@"文件超过 512 MB");
        return NO;
    }
    NSData *data = [NSData dataWithContentsOfFile:path];
    if (!data) {
        if (error) *error = MSMakeError(@"无法读取文件");
        return NO;
    }
    return [self requestPath:@"/api/upload" method:@"POST" bodyData:data
                 contentType:@"application/octet-stream" extraHeader:@"X-Filename"
                  extraValue:[path lastPathComponent] error:error] != nil;
}

- (NSString *)downloadArtwork:(MSOnlineTrack *)track {
    if (!track.hasArtwork) return nil;
    NSString *save = [MSArtworkCacheDir() stringByAppendingPathComponent:
                      [NSString stringWithFormat:@"%@.jpg", track.trackId]];
    NSDictionary *attrs = [[NSFileManager defaultManager] attributesOfItemAtPath:save error:NULL];
    if (attrs && [attrs[NSFileSize] longLongValue] > 0) return save;
    NSData *data = [self requestPath:[@"/api/artwork/" stringByAppendingString:track.trackId ?: @""]
                              method:@"GET" bodyData:nil contentType:nil extraHeader:nil extraValue:nil error:NULL];
    if (data && [data writeToFile:save atomically:YES]) return save;
    return nil;
}
@end
