#import "MSLyrics.h"
#import "MSUtilities.h"

@implementation MSLyricLine
+ (MSLyricLine *)lineWithTime:(NSInteger)ms text:(NSString *)text {
    MSLyricLine *l = [[MSLyricLine alloc] init];
    l.timeMs = ms;
    l.text = text ?: @"";
    return l;
}
@end

static BOOL MSIsDigitChar(unichar c) { return c >= '0' && c <= '9'; }

static BOOL MSLooksLikeTimeTag(NSString *inside) {
    NSUInteger n = [inside length];
    if (n < 4) return NO;
    NSRange colon = [inside rangeOfString:@":"];
    if (colon.location == NSNotFound || colon.location == 0) return NO;
    for (NSUInteger i = 0; i < colon.location; i++) {
        if (!MSIsDigitChar([inside characterAtIndex:i])) return NO;
    }
    if (colon.location + 1 >= n) return NO;
    return MSIsDigitChar([inside characterAtIndex:colon.location + 1]);
}

static NSInteger MSParseTimestamp(NSString *inside) {
    NSRange colon = [inside rangeOfString:@":"];
    if (colon.location == NSNotFound) return -1;
    NSUInteger n = [inside length];
    NSInteger minutes = 0;
    for (NSUInteger i = 0; i < colon.location; i++) {
        unichar c = [inside characterAtIndex:i];
        if (!MSIsDigitChar(c)) return -1;
        minutes = minutes * 10 + (c - '0');
    }
    if (colon.location + 1 >= n) return -1;
    NSString *rest = [inside substringFromIndex:colon.location + 1];
    NSUInteger rn = [rest length];
    NSInteger dot = -1;
    for (NSUInteger i = 0; i < rn; i++) {
        unichar c = [rest characterAtIndex:i];
        if (c == '.' || c == ':') { dot = (NSInteger)i; break; }
    }
    NSInteger seconds = 0, fraction = 0, fractionDigits = 0;
    if (dot < 0) {
        for (NSUInteger i = 0; i < rn; i++) {
            unichar c = [rest characterAtIndex:i];
            if (!MSIsDigitChar(c)) return -1;
            seconds = seconds * 10 + (c - '0');
        }
    } else {
        for (NSInteger i = 0; i < dot; i++) {
            unichar c = [rest characterAtIndex:(NSUInteger)i];
            if (!MSIsDigitChar(c)) return -1;
            seconds = seconds * 10 + (c - '0');
        }
        for (NSUInteger i = (NSUInteger)dot + 1; i < rn; i++) {
            unichar c = [rest characterAtIndex:i];
            if (!MSIsDigitChar(c)) return -1;
            if (fractionDigits < 3) {
                fraction = fraction * 10 + (c - '0');
                fractionDigits++;
            }
        }
        if (fractionDigits == 1) fraction *= 100;
        else if (fractionDigits == 2) fraction *= 10;
    }
    return (minutes * 60 + seconds) * 1000 + fraction;
}

NSArray<MSLyricLine *> *MSParseLrc(NSString *text, MSLrcInfo *outInfo) {
    NSMutableArray *stamps = [NSMutableArray array];
    NSMutableArray<NSString *> *plainLines = [NSMutableArray array];
    NSInteger offsetMs = 0;
    NSInteger seq = 0;
    for (NSString *rawLine in MSSplitLines(text)) {
        NSString *line = MSTrim(rawLine);
        if ([line length] == 0) continue;

        if ([line hasPrefix:@"["]) {
            NSRange close = [line rangeOfString:@"]"];
            if (close.location != NSNotFound && close.location > 0) {
                NSString *inside = [line substringWithRange:NSMakeRange(1, close.location - 1)];
                NSRange colon = [inside rangeOfString:@":"];
                if (colon.location != NSNotFound && !MSLooksLikeTimeTag(inside)) {
                    NSString *key = [[MSTrim([inside substringToIndex:colon.location]) lowercaseString] copy];
                    NSString *value = MSTrim([inside substringFromIndex:colon.location + 1]);
                    if ([key isEqualToString:@"offset"]) {
                        NSInteger v = [value integerValue];
                        if ([value length] > 0) offsetMs = v;
                    }
                }
            }
        }

        NSMutableArray<NSNumber *> *found = [NSMutableArray array];
        NSUInteger idx = 0, n = [line length];
        while (idx < n && [line characterAtIndex:idx] == '[') {
            NSRange search = NSMakeRange(idx + 1, n - idx - 1);
            NSRange close = [line rangeOfString:@"]" options:0 range:search];
            if (close.location == NSNotFound) break;
            NSString *inside = [line substringWithRange:NSMakeRange(idx + 1, close.location - idx - 1)];
            NSInteger ms = MSParseTimestamp(inside);
            if (ms < 0) break;
            [found addObject:@(ms)];
            idx = close.location + 1;
            while (idx < n && [line characterAtIndex:idx] == ' ') idx++;
        }
        if ([found count] > 0) {
            NSString *lyricText = MSTrim(idx < n ? [line substringFromIndex:idx] : @"");
            for (NSNumber *ms in found) {
                [stamps addObject:@[ms, lyricText, @(seq++)]];
            }
        } else if (![line hasPrefix:@"["]) {
            [plainLines addObject:line];
        }
    }

    NSMutableArray<MSLyricLine *> *lines = [NSMutableArray array];
    BOOL timed = NO;
    if ([stamps count] > 0) {
        NSArray *sorted = [stamps sortedArrayUsingComparator:^NSComparisonResult(NSArray *a, NSArray *b) {
            NSInteger ta = [a[0] integerValue], tb = [b[0] integerValue];
            if (ta != tb) return ta < tb ? NSOrderedAscending : NSOrderedDescending;
            NSInteger sa = [a[2] integerValue], sb = [b[2] integerValue];
            if (sa != sb) return sa < sb ? NSOrderedAscending : NSOrderedDescending;
            return NSOrderedSame;
        }];
        for (NSArray *item in sorted) {
            NSInteger ms = [item[0] integerValue] + offsetMs;
            if (ms < 0) ms = 0;
            [lines addObject:[MSLyricLine lineWithTime:ms text:item[1]]];
        }
        timed = YES;
    } else {
        for (NSString *line in plainLines) {
            [lines addObject:[MSLyricLine lineWithTime:-1 text:line]];
        }
    }
    if (outInfo) {
        outInfo->timed = timed;
        outInfo->offsetMs = offsetMs;
    }
    return lines;
}

NSString *MSFormatTimestamp(NSInteger timeMs) {
    if (timeMs < 0) return @"--:--.--";
    NSInteger minutes = timeMs / 60000;
    NSInteger seconds = (timeMs / 1000) % 60;
    NSInteger hundredths = (timeMs % 1000) / 10;
    return [NSString stringWithFormat:@"[%02ld:%02ld.%02ld]", (long)minutes, (long)seconds, (long)hundredths];
}

NSArray<NSString *> *MSSplitPlainLyricLines(NSString *text) {
    NSMutableArray *out = [NSMutableArray array];
    for (NSString *line in MSSplitLines(text)) {
        NSString *t = MSTrim(line);
        if ([t length] > 0) [out addObject:t];
    }
    return out;
}

@implementation MSLyrics {
    NSArray<MSLyricLine *> *_lines;
    NSString *_rawText;
    NSString *_source;
    BOOL _timed;
}
- (instancetype)init {
    self = [super init];
    if (self) {
        _lines = @[]; _rawText = @""; _source = @""; _timed = NO;
    }
    return self;
}
- (NSArray<MSLyricLine *> *)lines { return _lines ?: @[]; }
- (NSString *)rawText { return _rawText ?: @""; }
- (NSString *)source { return _source ?: @""; }
- (BOOL)timed { return _timed; }
- (void)setTimed:(BOOL)t { _timed = t; }
- (void)clear {
    _lines = @[]; _rawText = @""; _source = @""; _timed = NO;
}
- (void)setSource:(NSString *)s { _source = [s copy] ?: @""; }
- (void)setRawText:(NSString *)t { _rawText = [t copy] ?: @""; }
- (BOOL)hasAny { return [_lines count] > 0; }

- (BOOL)loadText:(NSString *)text source:(NSString *)source forceTimed:(BOOL)forceTimed {
    MSLrcInfo info = {NO, 0};
    NSArray<MSLyricLine *> *parsed = MSParseLrc(text ?: @"", &info);
    if ([parsed count] == 0) return NO;
    _rawText = [text copy] ?: @"";
    _source = [source copy] ?: @"";
    _timed = info.timed || forceTimed;
    NSMutableArray *out = [NSMutableArray arrayWithCapacity:[parsed count]];
    for (MSLyricLine *l in parsed) {
        [out addObject:[MSLyricLine lineWithTime:(info.timed ? l.timeMs : -1) text:l.text]];
    }
    _lines = out;
    return YES;
}
- (BOOL)loadTextForOnline:(NSString *)text {
    return [self loadText:text source:@"在线歌词" forceTimed:NO];
}
- (BOOL)loadForTrack:(NSString *)audioPath titleTag:(NSString *)titleTag
       embeddedText:(NSString *)embeddedText
             finder:(NSString *(^)(NSString *, NSString *))finder {
    [self clear];
    NSString *unsyncedFallback = nil;
    if ([embeddedText length] > 0) {
        MSLrcInfo info = {NO, 0};
        NSArray *parsed = MSParseLrc(embeddedText, &info);
        if (info.timed) {
            if ([self loadText:embeddedText source:@"内嵌同步歌词" forceTimed:YES]) return YES;
        } else if ([parsed count] > 0) {
            unsyncedFallback = embeddedText;
        }
    }
    NSString *stem = MSStemOf([audioPath lastPathComponent]);
    if (finder) {
        NSString *sidecar = finder(audioPath, stem);
        if (sidecar && [self loadText:sidecar source:@"同名 LRC" forceTimed:NO]) return YES;
        if ([titleTag length] > 0 && ![titleTag isEqualToString:stem]) {
            NSString *byTitle = finder(audioPath, titleTag);
            if (byTitle && [self loadText:byTitle source:@"标题 LRC" forceTimed:NO]) return YES;
        }
    }
    if (unsyncedFallback) {
        return [self loadText:unsyncedFallback source:@"内嵌歌词 · 未打轴" forceTimed:NO];
    }
    return NO;
}
- (NSInteger)indexAtMs:(NSInteger)positionMs {
    NSArray *lines = _lines;
    if ([lines count] == 0 || !_timed) return -1;
    NSInteger low = 0, high = (NSInteger)[lines count] - 1, answer = -1;
    while (low <= high) {
        NSInteger mid = (low + high) / 2;
        NSInteger t = [(MSLyricLine *)lines[(NSUInteger)mid] timeMs];
        if (t >= 0 && t <= positionMs) {
            answer = mid;
            low = mid + 1;
        } else {
            high = mid - 1;
        }
    }
    return answer;
}
- (MSLyricLine *)currentLineAt:(double)seconds {
    NSInteger idx = [self indexAtMs:(NSInteger)(seconds * 1000.0)];
    if (idx < 0 || idx >= (NSInteger)[_lines count]) return nil;
    return _lines[(NSUInteger)idx];
}
- (void)copyFrom:(MSLyrics *)other {
    _lines = other.lines;
    _rawText = other.rawText;
    _source = other.source;
    _timed = other.timed;
}
@end
