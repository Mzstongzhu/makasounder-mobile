#import "MSUtilities.h"

NSString *MSTrim(NSString *s) {
    if (!s) return @"";
    return [s stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
}

NSArray<NSString *> *MSSplitLines(NSString *text) {
    if (!text) return @[];
    NSString *n = [text stringByReplacingOccurrencesOfString:@"\r\n" withString:@"\n"];
    n = [n stringByReplacingOccurrencesOfString:@"\r" withString:@"\n"];
    return [n componentsSeparatedByString:@"\n"];
}

NSString *MSCleanTagText(NSString *s) {
    if (!s) return @"";
    NSMutableString *out = [NSMutableString string];
    BOOL lastWasSpace = NO;
    NSUInteger n = [s length];
    for (NSUInteger i = 0; i < n; i++) {
        unichar ch = [s characterAtIndex:i];
        if (ch == 0) continue;
        if (ch == '\n' || ch == '\r' || ch == '\t' || ch == ' ') {
            if (!lastWasSpace) [out appendString:@" "];
            lastWasSpace = YES;
            continue;
        }
        [out appendFormat:@"%C", ch];
        lastWasSpace = NO;
    }
    return MSTrim(out);
}

NSString *MSFormatTime(double seconds) {
    if (isnan(seconds) || seconds < 0) return @"00:00";
    long total = (long)seconds;
    return [NSString stringWithFormat:@"%02ld:%02ld", total / 60, total % 60];
}

NSString *MSFileNameOf(NSString *path) {
    if (!path) return @"";
    if ([path hasPrefix:@"file://"]) {
        NSString *p = [[NSURL URLWithString:path] path];
        if (p) return [p lastPathComponent];
    }
    NSString *cleaned = path;
    if ([cleaned hasSuffix:@"/"] && [cleaned length] > 1)
        cleaned = [cleaned substringToIndex:[cleaned length] - 1];
    NSRange r = [cleaned rangeOfString:@"/" options:NSBackwardsSearch];
    if (r.location != NSNotFound) return [cleaned substringFromIndex:r.location + 1];
    return cleaned;
}

NSString *MSStemOf(NSString *name) {
    NSString *file = MSFileNameOf(name);
    NSRange dot = [file rangeOfString:@"." options:NSBackwardsSearch];
    if (dot.location == NSNotFound || dot.location == 0) return file;
    return [file substringToIndex:dot.location];
}

NSString *MSExtOf(NSString *name) {
    NSString *file = MSFileNameOf(name);
    NSRange dot = [file rangeOfString:@"." options:NSBackwardsSearch];
    if (dot.location == NSNotFound) return @"";
    return [[file substringFromIndex:dot.location + 1] lowercaseString];
}

BOOL MSIsSupportedAudioName(NSString *name) {
    static NSSet *exts = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        exts = [NSSet setWithObjects:@"mp3", @"flac", @"wav", @"m4a", @"aac", @"ogg",
                @"oga", @"opus", @"ape", @"wma", @"aif", @"aiff", @"caf", @"mp4", @"alac", nil];
    });
    return [exts containsObject:MSExtOf(name)];
}

NSString *MSURLEncode(NSString *s) {
    if (!s) return @"";
    static NSCharacterSet *allowed = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSMutableCharacterSet *cs = [[NSCharacterSet characterSetWithCharactersInString:
                @"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.~"] mutableCopy];
        allowed = cs;
    });
    return [s stringByAddingPercentEncodingWithAllowedCharacters:allowed] ?: @"";
}

NSString *MSDecodeText(NSData *data) {
    if (!data || [data length] == 0) return @"";
    const unsigned char *b = (const unsigned char *)[data bytes];
    NSUInteger n = [data length];
    if (n >= 3 && b[0] == 0xEF && b[1] == 0xBB && b[2] == 0xBF) {
        return [[NSString alloc] initWithData:[data subdataWithRange:NSMakeRange(3, n - 3)]
                                     encoding:NSUTF8StringEncoding] ?: @"";
    }
    if (n >= 2 && b[0] == 0xFF && b[1] == 0xFE) {
        return [[NSString alloc] initWithData:[data subdataWithRange:NSMakeRange(2, n - 2)]
                                     encoding:NSUTF16LittleEndianStringEncoding] ?: @"";
    }
    if (n >= 2 && b[0] == 0xFE && b[1] == 0xFF) {
        return [[NSString alloc] initWithData:[data subdataWithRange:NSMakeRange(2, n - 2)]
                                     encoding:NSUTF16BigEndianStringEncoding] ?: @"";
    }
    NSString *utf8 = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    if (utf8) return utf8;
    NSStringEncoding gb = CFStringConvertEncodingToNSStringEncoding(kCFStringEncodingGB_18030_2000);
    NSString *s = [[NSString alloc] initWithData:data encoding:gb];
    if (s) return s;
    return [[NSString alloc] initWithData:data encoding:NSISOLatin1StringEncoding] ?: @"";
}

NSString *MSDocumentsDir(void) {
    NSArray *arr = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES);
    NSString *dir = [arr count] > 0 ? arr[0] : NSTemporaryDirectory();
    MSEnsureDir(dir);
    return dir;
}

void MSEnsureDir(NSString *path) {
    if (!path || [path length] == 0) return;
    NSFileManager *fm = [NSFileManager defaultManager];
    BOOL isDir = NO;
    if (![fm fileExistsAtPath:path isDirectory:&isDir]) {
        [fm createDirectoryAtPath:path withIntermediateDirectories:YES attributes:nil error:NULL];
    }
}

NSString *MSMusicDir(void) {
    NSString *d = [MSDocumentsDir() stringByAppendingPathComponent:@"Music"];
    MSEnsureDir(d);
    return d;
}
NSString *MSLyricsDir(void) {
    NSString *d = [MSDocumentsDir() stringByAppendingPathComponent:@"Lyrics"];
    MSEnsureDir(d);
    return d;
}
NSString *MSPluginsDir(void) {
    NSString *d = [MSDocumentsDir() stringByAppendingPathComponent:@"plugins"];
    MSEnsureDir(d);
    return d;
}
NSString *MSCachesDir(void) {
    NSArray *arr = NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES);
    NSString *d = [arr count] > 0 ? arr[0] : NSTemporaryDirectory();
    MSEnsureDir(d);
    return d;
}
NSString *MSOnlineCacheDir(void) {
    NSString *d = [MSCachesDir() stringByAppendingPathComponent:@"online"];
    MSEnsureDir(d);
    return d;
}
NSString *MSArtworkCacheDir(void) {
    NSString *d = [MSCachesDir() stringByAppendingPathComponent:@"artwork"];
    MSEnsureDir(d);
    return d;
}

BOOL MSFileExists(NSString *path) {
    return path && [[NSFileManager defaultManager] fileExistsAtPath:path];
}

NSData *MSReadFile(NSString *path) {
    if (!path) return nil;
    return [NSData dataWithContentsOfFile:path];
}

BOOL MSWriteDataToFile(NSData *data, NSString *path) {
    if (!data || !path) return NO;
    NSString *dir = [path stringByDeletingLastPathComponent];
    MSEnsureDir(dir);
    return [data writeToFile:path atomically:YES];
}

NSString *MSStr(id any) {
    if (!any || any == [NSNull null]) return @"";
    if ([any isKindOfClass:[NSString class]]) return any;
    if ([any isKindOfClass:[NSNumber class]]) return [any stringValue];
    return [any description];
}

double MSNum(id any) {
    if (!any || any == [NSNull null]) return 0;
    if ([any isKindOfClass:[NSNumber class]]) return [any doubleValue];
    if ([any isKindOfClass:[NSString class]]) return [any doubleValue];
    return 0;
}

NSString *MSAddressOf(id obj) {
    return [NSString stringWithFormat:@"%p", obj];
}
