#import "MSModels.h"
#import "MSUtilities.h"

NSError *MSMakeError(NSString *message) {
    return [NSError errorWithDomain:@"com.makasounder.mobile" code:1
                           userInfo:@{NSLocalizedDescriptionKey: message ?: @"未知错误"}];
}

@implementation MSTrack
- (instancetype)init {
    self = [super init];
    if (self) {
        _path = @""; _title = @""; _artist = @""; _album = @""; _year = @""; _genre = @"";
        _codec = @""; _onlineTrackId = @""; _onlineUrl = @""; _onlineExt = @"";
    }
    return self;
}
- (NSString *)displayTitle {
    if ([_title length] > 0) return _title;
    return MSStemOf(MSFileNameOf(_path));
}
- (NSString *)displayArtist { return _artist ?: @""; }
- (BOOL)isOnlineTrack { return _isOnline || [_onlineTrackId length] > 0; }
- (NSString *)identity {
    if ([self isOnlineTrack]) return [NSString stringWithFormat:@"online:%@:%@", _onlineTrackId, _title];
    return [NSString stringWithFormat:@"local:%@", _path];
}
+ (MSTrack *)fromLocalFile:(NSString *)path {
    MSTrack *t = [[MSTrack alloc] init];
    t.path = path ?: @"";
    t.title = MSStemOf(MSFileNameOf(path));
    return t;
}
+ (MSTrack *)fromOnline:(MSOnlineTrack *)ot serverUrl:(NSString *)serverUrl {
    MSTrack *t = [[MSTrack alloc] init];
    t.isOnline = YES;
    t.onlineTrackId = ot.trackId ?: @"";
    NSString *base = serverUrl ?: @"";
    while ([base hasSuffix:@"/"] && [base length] > 0) base = [base substringToIndex:[base length] - 1];
    NSString *dl = ot.downloadUrl ?: @"";
    if ([dl length] > 0 && ![dl hasPrefix:@"http://"] && ![dl hasPrefix:@"https://"]) {
        dl = [base stringByAppendingString:dl];
    }
    t.onlineUrl = dl;
    t.onlineExt = ot.ext ?: @"";
    t.title = ot.title ?: @"";
    t.artist = ot.artist ?: @"";
    t.album = ot.album ?: @"";
    t.hasArtwork = ot.hasArtwork;
    return t;
}
- (NSDictionary *)dictionary {
    return @{@"path": _path ?: @"", @"title": _title ?: @"", @"artist": _artist ?: @"",
             @"album": _album ?: @"", @"year": _year ?: @"", @"genre": _genre ?: @"",
             @"codec": _codec ?: @"", @"durationSec": @(_durationSec), @"hasArtwork": @(_hasArtwork),
             @"isOnline": @(_isOnline), @"onlineTrackId": _onlineTrackId ?: @"",
             @"onlineUrl": _onlineUrl ?: @"", @"onlineExt": _onlineExt ?: @""};
}
+ (MSTrack *)fromDictionary:(NSDictionary *)d {
    MSTrack *t = [[MSTrack alloc] init];
    if (![d isKindOfClass:[NSDictionary class]]) return t;
    t.path = MSStr(d[@"path"]);
    t.title = MSStr(d[@"title"]);
    t.artist = MSStr(d[@"artist"]);
    t.album = MSStr(d[@"album"]);
    t.year = MSStr(d[@"year"]);
    t.genre = MSStr(d[@"genre"]);
    t.codec = MSStr(d[@"codec"]);
    t.durationSec = MSNum(d[@"durationSec"]);
    t.hasArtwork = MSNum(d[@"hasArtwork"]) != 0;
    t.isOnline = MSNum(d[@"isOnline"]) != 0;
    t.onlineTrackId = MSStr(d[@"onlineTrackId"]);
    t.onlineUrl = MSStr(d[@"onlineUrl"]);
    t.onlineExt = MSStr(d[@"onlineExt"]);
    return t;
}
@end

@implementation MSOnlineTrack
- (instancetype)init {
    self = [super init];
    if (self) {
        _trackId = @""; _title = @""; _artist = @""; _album = @""; _duration = @"";
        _downloadUrl = @""; _streamUrl = @""; _ext = @"";
    }
    return self;
}
- (NSString *)displayLine {
    NSMutableString *s = [NSMutableString stringWithString:_title ?: @""];
    if ([_artist length] > 0) [s appendFormat:@"  ·  %@", _artist];
    if ([_album length] > 0) [s appendFormat:@"  ·  %@", _album];
    if ([_duration length] > 0) [s appendFormat:@"  (%@)", _duration];
    return s;
}
+ (MSOnlineTrack *)fromDictionary:(NSDictionary *)json {
    if (![json isKindOfClass:[NSDictionary class]]) return nil;
    NSString *tid = MSStr(json[@"id"]);
    if ([tid length] == 0) return nil;
    MSOnlineTrack *t = [[MSOnlineTrack alloc] init];
    t.trackId = tid;
    t.title = MSStr(json[@"title"]);
    t.artist = MSStr(json[@"artist"]);
    t.album = MSStr(json[@"album"]);
    t.duration = MSStr(json[@"duration"]);
    t.downloadUrl = MSStr(json[@"download"]);
    t.streamUrl = MSStr(json[@"stream"]);
    t.ext = MSStr(json[@"ext"]);
    t.hasLyrics = MSNum(json[@"lyrics"]) != 0;
    t.hasArtwork = MSNum(json[@"artwork"]) != 0;
    return t;
}
@end

@implementation MSLyricVersion
- (NSString *)displayLine {
    NSString *who = [_author length] > 0 ? _author : @"匿名";
    NSString *date = @"未知时间";
    if (_created > 0) {
        NSDate *d = [NSDate dateWithTimeIntervalSince1970:(NSTimeInterval)_created];
        NSDateFormatter *f = [[NSDateFormatter alloc] init];
        f.locale = [[NSLocale alloc] initWithLocaleIdentifier:@"en_US_POSIX"];
        f.dateFormat = @"yyyy-MM-dd HH:mm";
        date = [f stringFromDate:d];
    }
    return [NSString stringWithFormat:@"👍 %ld · %@ · %@", (long)_likes, who, date];
}
+ (MSLyricVersion *)fromDictionary:(NSDictionary *)json {
    MSLyricVersion *v = [[MSLyricVersion alloc] init];
    if (![json isKindOfClass:[NSDictionary class]]) return v;
    v.versionId = MSStr(json[@"id"]);
    v.track = MSStr(json[@"track"]);
    v.author = MSStr(json[@"author"]);
    v.likes = (NSInteger)MSNum(json[@"likes"]);
    v.created = (long long)MSNum(json[@"created"]);
    return v;
}
@end
