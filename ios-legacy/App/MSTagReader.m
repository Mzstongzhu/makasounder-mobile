#import "MSTagReader.h"
#import "MSUtilities.h"
#import "MSLyrics.h"
#import <stdlib.h>
#import <string.h>

@implementation MSTrackMetadata
- (instancetype)init {
    self = [super init];
    if (self) {
        _title = @""; _artist = @""; _album = @""; _year = @""; _genre = @""; _codec = @"";
    }
    return self;
}
@end

static const NSUInteger kMaxTagRead = 48 * 1024 * 1024;

static inline uint32_t MSBe32(const uint8_t *b, NSUInteger o) {
    return ((uint32_t)b[o] << 24) | ((uint32_t)b[o + 1] << 16) | ((uint32_t)b[o + 2] << 8) | b[o + 3];
}
static inline uint32_t MSLe32(const uint8_t *b, NSUInteger o) {
    return (uint32_t)b[o] | ((uint32_t)b[o + 1] << 8) | ((uint32_t)b[o + 2] << 16) | ((uint32_t)b[o + 3] << 24);
}
static inline uint16_t MSLe16(const uint8_t *b, NSUInteger o) {
    return (uint16_t)((uint16_t)b[o] | ((uint16_t)b[o + 1] << 8));
}
static inline uint32_t MSU24Be(const uint8_t *b, NSUInteger o) {
    return ((uint32_t)b[o] << 16) | ((uint32_t)b[o + 1] << 8) | b[o + 2];
}
static inline uint32_t MSSyncsafe32(const uint8_t *b, NSUInteger o) {
    return ((uint32_t)(b[o] & 0x7F) << 21) | ((uint32_t)(b[o + 1] & 0x7F) << 14)
         | ((uint32_t)(b[o + 2] & 0x7F) << 7) | (uint32_t)(b[o + 3] & 0x7F);
}
static inline uint64_t MSBe64(const uint8_t *b, NSUInteger o) {
    return ((uint64_t)MSBe32(b, o) << 32) | (uint64_t)MSBe32(b, o + 4);
}
static BOOL MSEqBytes(const uint8_t *b, NSUInteger len, NSUInteger off, const char *s) {
    NSUInteger n = strlen(s);
    if (off + n > len) return NO;
    return memcmp(b + off, s, n) == 0;
}
static BOOL MSEqBytesAt(const uint8_t *b, NSUInteger off, const char *s, NSUInteger n) {
    return memcmp(b + off, s, n) == 0;
}
#define MMSET_FIELD(fieldLvalue, valueExpr) do { \
    NSString *cur__ = (fieldLvalue); \
    if ([cur__ length] == 0) { \
        NSString *val__ = (valueExpr); \
        if ([val__ length] > 0) (fieldLvalue) = val__; \
    } \
} while (0)
static NSString *MSLatin1(const uint8_t *b, NSUInteger off, NSUInteger len) {
    if (len == 0) return @"";
    return [[NSString alloc] initWithBytes:b + off length:len encoding:NSISOLatin1StringEncoding] ?: @"";
}

static NSData *MSDeunsyncData(const uint8_t *b, NSUInteger start, NSUInteger end) {
    NSMutableData *out = [NSMutableData data];
    BOOL prevFF = NO;
    for (NSUInteger i = start; i < end; i++) {
        uint8_t c = b[i];
        if (prevFF && c == 0x00) { prevFF = NO; continue; }
        [out appendBytes:&c length:1];
        prevFF = (c == 0xFF);
    }
    return out;
}

static NSString *MSDecodeId3Text(const uint8_t *b, NSUInteger off, NSUInteger len, int enc) {
    if (off >= len + off || (NSInteger)len <= 0) {
        if ((NSInteger)len <= 0) return @"";
    }
    NSData *data = [NSData dataWithBytes:b + off length:len];
    if (enc == 0) {
        return MSCleanTagText(MSDecodeText(data));
    }
    if (enc == 1) {
        if (len >= 2) {
            if (b[off] == 0xFF && b[off + 1] == 0xFE) {
                return MSCleanTagText([[NSString alloc] initWithData:[data subdataWithRange:NSMakeRange(2, len - 2)]
                                                             encoding:NSUTF16LittleEndianStringEncoding] ?: @"");
            }
            if (b[off] == 0xFE && b[off + 1] == 0xFF) {
                return MSCleanTagText([[NSString alloc] initWithData:[data subdataWithRange:NSMakeRange(2, len - 2)]
                                                             encoding:NSUTF16BigEndianStringEncoding] ?: @"");
            }
        }
        return MSCleanTagText([[NSString alloc] initWithData:data encoding:NSUTF16LittleEndianStringEncoding] ?: @"");
    }
    if (enc == 2) {
        return MSCleanTagText([[NSString alloc] initWithData:data encoding:NSUTF16BigEndianStringEncoding] ?: @"");
    }
    NSString *s = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    return MSCleanTagText(s ?: MSDecodeText(data));
}

static NSString *MSReadTerminated(const uint8_t *b, NSUInteger start, NSUInteger end,
                                  int enc, NSUInteger *nextPos) {
    if (start >= end) { if (nextPos) *nextPos = end; return @""; }
    NSUInteger i = start;
    if (enc == 1 || enc == 2) {
        while (i + 1 < end) {
            if (b[i] == 0 && b[i + 1] == 0) {
                if (nextPos) *nextPos = i + 2;
                return MSDecodeId3Text(b, start, i - start, enc);
            }
            i += 2;
        }
        if (nextPos) *nextPos = end;
        return MSDecodeId3Text(b, start, end - start, enc);
    }
    while (i < end) {
        if (b[i] == 0) {
            if (nextPos) *nextPos = i + 1;
            return MSDecodeId3Text(b, start, i - start, enc);
        }
        i++;
    }
    if (nextPos) *nextPos = end;
    return MSDecodeId3Text(b, start, end - start, enc);
}

static NSString *MSReadCString(const uint8_t *b, NSUInteger start, NSUInteger end, NSUInteger *nextPos) {
    NSUInteger i = start;
    while (i < end) {
        if (b[i] == 0) {
            if (nextPos) *nextPos = i + 1;
            return MSLatin1(b, start, i - start);
        }
        i++;
    }
    if (nextPos) *nextPos = end;
    return MSLatin1(b, start, end - start);
}

static void MSParseTlen(MSTrackMetadata *info, NSString *len) {
    long long ms = [MSTrim(len) longLongValue];
    if (ms > 0) info.durationSec = (double)ms / 1000.0;
}

static NSString *MSMakeLrcFromSylt(const uint8_t *d, NSUInteger off, NSUInteger size) {
    if (size < 7) return @"";
    int encoding = d[off];
    NSUInteger end = off + size;
    NSUInteger afterDesc = 0;
    MSReadTerminated(d, off + 6, end, encoding, &afterDesc);
    NSUInteger pos = afterDesc;
    if (pos >= end) return @"";
    NSMutableArray *entries = [NSMutableArray array];
    NSInteger seq = 0;
    while (pos < end) {
        NSUInteger next = 0;
        NSString *text = MSReadTerminated(d, pos, end, encoding, &next);
        pos = next;
        if (pos + 4 > end) break;
        NSInteger timeMs = (NSInteger)MSBe32(d, pos);
        pos += 4;
        [entries addObject:@[@(timeMs), text ?: @"", @(seq++)]];
        if (pos >= end) break;
    }
    if ([entries count] == 0) return @"";
    NSArray *sorted = [entries sortedArrayUsingComparator:^NSComparisonResult(NSArray *a, NSArray *b) {
        NSInteger ta = [a[0] integerValue], tb = [b[0] integerValue];
        if (ta != tb) return ta < tb ? NSOrderedAscending : NSOrderedDescending;
        NSInteger sa = [a[2] integerValue], sb = [b[2] integerValue];
        if (sa != sb) return sa < sb ? NSOrderedAscending : NSOrderedDescending;
        return NSOrderedSame;
    }];
    NSMutableString *out = [NSMutableString string];
    for (NSArray *item in sorted) {
        [out appendString:MSFormatTimestamp([item[0] integerValue])];
        [out appendString:item[1]];
        [out appendString:@"\r\n"];
    }
    return out;
}

static void MSReadId3v2(MSTrackMetadata *info, const uint8_t *fileBytes, NSUInteger fileLen) {
    if (fileLen < 10) return;
    if (!(fileBytes[0] == 'I' && fileBytes[1] == 'D' && fileBytes[2] == '3')) return;
    int major = fileBytes[3];
    int flags = fileBytes[5];
    NSUInteger tagSize = MSSyncsafe32(fileBytes, 6);
    if (tagSize == 0) return;
    NSUInteger payloadEnd = 10 + MIN(tagSize, kMaxTagRead);
    if (payloadEnd > fileLen) payloadEnd = fileLen;
    if (payloadEnd <= 10) return;

    NSData *tagData = [NSData dataWithBytes:fileBytes + 10 length:payloadEnd - 10];
    if (flags & 0x80) {
        tagData = MSDeunsyncData(fileBytes + 10, 0, payloadEnd - 10);
    }
    const uint8_t *tag = (const uint8_t *)[tagData bytes];
    NSUInteger tagLen = [tagData length];
    if (tagLen < 4) return;

    NSUInteger pos = 0;
    if (flags & 0x40) {
        if (major == 3 && tagLen >= 4) {
            NSUInteger ext = MSBe32(tag, 0);
            pos = MIN(4 + ext, tagLen);
        } else if (major == 4 && tagLen >= 4) {
            NSUInteger ext = MSSyncsafe32(tag, 0);
            pos = MIN(ext, tagLen);
        }
    }

    NSData *bestArt = nil;
    int bestArtType = -1;
    NSString *syltLyrics = @"";
    NSString *usltLyrics = @"";

    while (pos < tagLen) {
        NSString *frameId = @"";
        NSUInteger frameSize = 0;
        int frameFlags = 0;
        NSUInteger frameHeader = 0;
        if (major == 2) {
            if (pos + 6 > tagLen) break;
            if (tag[pos] == 0) break;
            frameId = MSLatin1(tag, pos, 3);
            frameSize = MSU24Be(tag, pos + 3);
            frameHeader = 6;
        } else {
            if (pos + 10 > tagLen) break;
            if (tag[pos] == 0) break;
            frameId = MSLatin1(tag, pos, 4);
            frameSize = (major == 4) ? MSSyncsafe32(tag, pos + 4) : MSBe32(tag, pos + 4);
            frameFlags = ((int)tag[pos + 8] << 8) | (int)tag[pos + 9];
            frameHeader = 10;
        }
        if (frameSize == 0 || pos + frameHeader + frameSize > tagLen) break;
        NSUInteger dataOff = pos + frameHeader;
        NSUInteger size = frameSize;
        BOOL usable = YES;
        if (major == 3) {
            if (frameFlags & 0x00C0) usable = NO;
            if (frameFlags & 0x0020) {
                if (size < 1) usable = NO; else { dataOff += 1; size -= 1; }
            }
        } else if (major == 4) {
            int formatFlags = frameFlags & 0xFF;
            if (formatFlags & 0x0C) usable = NO;
            if (formatFlags & 0x40) {
                if (size < 1) usable = NO; else { dataOff += 1; size -= 1; }
            }
            if (formatFlags & 0x01) {
                if (size < 4) usable = NO; else { dataOff += 4; size -= 4; }
            }
        }

        NSData *frameData = nil;
        const uint8_t *fdata = tag;
        NSUInteger fbase = dataOff;
        if (major == 4 && usable && (frameFlags & 0x0002)) {
            frameData = MSDeunsyncData(tag, dataOff, dataOff + size);
            fdata = (const uint8_t *)[frameData bytes];
            fbase = 0;
            size = [frameData length];
        }

        if (usable && size >= 1) {
            int enc = fdata[fbase];
            if (major == 2) {
                if ([frameId isEqualToString:@"TT2"]) MMSET_FIELD(info.title, MSDecodeId3Text(fdata, fbase + 1, size - 1, enc));
                else if ([frameId isEqualToString:@"TP1"]) MMSET_FIELD(info.artist, MSDecodeId3Text(fdata, fbase + 1, size - 1, enc));
                else if ([frameId isEqualToString:@"TAL"]) MMSET_FIELD(info.album, MSDecodeId3Text(fdata, fbase + 1, size - 1, enc));
                else if ([frameId isEqualToString:@"TYE"]) MMSET_FIELD(info.year, MSDecodeId3Text(fdata, fbase + 1, size - 1, enc));
                else if ([frameId isEqualToString:@"TCO"]) MMSET_FIELD(info.genre, MSDecodeId3Text(fdata, fbase + 1, size - 1, enc));
                else if ([frameId isEqualToString:@"TLE"]) MSParseTlen(info, MSDecodeId3Text(fdata, fbase + 1, size - 1, enc));
            } else {
                if ([frameId isEqualToString:@"TIT2"]) MMSET_FIELD(info.title, MSDecodeId3Text(fdata, fbase + 1, size - 1, enc));
                else if ([frameId isEqualToString:@"TPE1"]) MMSET_FIELD(info.artist, MSDecodeId3Text(fdata, fbase + 1, size - 1, enc));
                else if ([frameId isEqualToString:@"TALB"]) MMSET_FIELD(info.album, MSDecodeId3Text(fdata, fbase + 1, size - 1, enc));
                else if ([frameId isEqualToString:@"TDRC"] || [frameId isEqualToString:@"TYER"]) MMSET_FIELD(info.year, MSDecodeId3Text(fdata, fbase + 1, size - 1, enc));
                else if ([frameId isEqualToString:@"TCON"]) MMSET_FIELD(info.genre, MSDecodeId3Text(fdata, fbase + 1, size - 1, enc));
                else if ([frameId isEqualToString:@"TLEN"]) MSParseTlen(info, MSDecodeId3Text(fdata, fbase + 1, size - 1, enc));
            }
        }

        if (usable) {
            if ([frameId isEqualToString:@"USLT"] || [frameId isEqualToString:@"ULT"]) {
                if (size > 4) {
                    int enc = fdata[fbase];
                    NSUInteger end = fbase + size;
                    NSUInteger afterDesc = 0;
                    MSReadTerminated(fdata, fbase + 4, end, enc, &afterDesc);
                    if (afterDesc < end) {
                        NSString *text = MSDecodeId3Text(fdata, afterDesc, end - afterDesc, enc);
                        if ([text length] > 0 && [usltLyrics length] == 0) usltLyrics = text;
                    }
                }
            } else if ([frameId isEqualToString:@"SYLT"] || [frameId isEqualToString:@"SLT"]) {
                if (size > 7 && (int)fdata[fbase + 4] == 1) {
                    NSString *lrc = MSMakeLrcFromSylt(fdata, fbase, size);
                    if ([lrc length] > 0) syltLyrics = lrc;
                }
            } else if ([frameId isEqualToString:@"APIC"] || [frameId isEqualToString:@"PIC"]) {
                if (size > 4) {
                    int enc = fdata[fbase];
                    NSUInteger p = fbase + 1;
                    NSUInteger end = fbase + size;
                    if ([frameId isEqualToString:@"PIC"]) {
                        if (p + 3 <= end) p += 3;
                    } else {
                        NSUInteger next = 0;
                        MSReadCString(fdata, p, end, &next);
                        p = next;
                    }
                    if (p < end) {
                        int pictureType = fdata[p];
                        p += 1;
                        NSUInteger afterDesc = 0;
                        MSReadTerminated(fdata, p, end, enc, &afterDesc);
                        p = afterDesc;
                        if (p < end) {
                            NSData *art = [NSData dataWithBytes:fdata + p length:end - p];
                            BOOL prefer = (bestArt == nil) || (pictureType == 3);
                            if (prefer && [art length] > 0) {
                                bestArt = art;
                                bestArtType = pictureType;
                            }
                        }
                    }
                }
            }
        }
        pos += frameHeader + frameSize;
    }
    if ([syltLyrics length] > 0) info.embeddedLyrics = syltLyrics;
    else if ([usltLyrics length] > 0) info.embeddedLyrics = usltLyrics;
    if (bestArt && !info.artworkData) info.artworkData = bestArt;
}

static NSString *MSID3v1Field(const uint8_t *endBytes, NSUInteger base, NSUInteger off, NSUInteger len) {
    NSUInteger s = base + off, e = s + len;
    while (e > s && endBytes[e - 1] == 0) e--;
    if (e <= s) return @"";
    return MSDecodeText([NSData dataWithBytes:endBytes + s length:e - s]);
}

static void MSReadId3v1(MSTrackMetadata *info, const uint8_t *endBytes, NSUInteger endLen) {
    if (endLen < 128) return;
    NSUInteger base = endLen - 128;
    if (!(endBytes[base] == 'T' && endBytes[base + 1] == 'A' && endBytes[base + 2] == 'G')) return;
    MMSET_FIELD(info.title, MSID3v1Field(endBytes, base, 3, 30));
    MMSET_FIELD(info.artist, MSID3v1Field(endBytes, base, 33, 30));
    MMSET_FIELD(info.album, MSID3v1Field(endBytes, base, 63, 30));
    MMSET_FIELD(info.year, MSID3v1Field(endBytes, base, 93, 4));
}

static void MSReadApeTag(MSTrackMetadata *info, const uint8_t *endBytes, NSUInteger endLen) {
    if (endLen < 32) return;
    NSInteger footer = -1;
    for (NSInteger i = (NSInteger)endLen - 32; i >= 0; i--) {
        if (memcmp(endBytes + i, "APETAGEX", 8) == 0) { footer = i; break; }
    }
    if (footer < 0) return;
    NSUInteger f = (NSUInteger)footer;
    NSUInteger tagSize = MSLe32(endBytes, f + 12);
    NSUInteger itemCount = MSLe32(endBytes, f + 16);
    if (tagSize > f + 32) return;
    NSUInteger start = f + 32 - tagSize;
    if (start >= f) return;
    NSUInteger p = start;
    for (NSUInteger idx = 0; idx < itemCount && p + 8 < f; idx++) {
        NSUInteger valueSize = MSLe32(endBytes, p);
        p += 8;
        NSUInteger keyEnd = p;
        while (keyEnd < f && endBytes[keyEnd] != 0) keyEnd++;
        NSString *key = [[MSLatin1(endBytes, p, keyEnd - p) lowercaseString] copy];
        p = keyEnd + 1;
        if (p + valueSize > endLen) break;
        NSData *value = [NSData dataWithBytes:endBytes + p length:valueSize];
        p += valueSize;
        if ([key isEqualToString:@"title"]) MMSET_FIELD(info.title, MSDecodeText(value));
        else if ([key isEqualToString:@"artist"]) MMSET_FIELD(info.artist, MSDecodeText(value));
        else if ([key isEqualToString:@"album"]) MMSET_FIELD(info.album, MSDecodeText(value));
        else if ([key isEqualToString:@"year"]) MMSET_FIELD(info.year, MSDecodeText(value));
        else if ([key isEqualToString:@"genre"]) MMSET_FIELD(info.genre, MSDecodeText(value));
        else if ([key isEqualToString:@"lyrics"]) {
            if (!info.embeddedLyrics) info.embeddedLyrics = MSDecodeText(value);
        } else if ([key hasPrefix:@"cover art"] && !info.artworkData) {
            const uint8_t *v = (const uint8_t *)[value bytes];
            for (NSUInteger z = 0; z + 1 < [value length]; z++) {
                if (v[z] == 0) {
                    info.artworkData = [NSData dataWithBytes:v + z + 1 length:[value length] - z - 1];
                    break;
                }
            }
        }
    }
}

static void MSParseVorbisComment(MSTrackMetadata *info, const uint8_t *b, NSUInteger start, NSUInteger end) {
    NSUInteger p = start;
    if (p + 4 > end) return;
    NSUInteger vendorLen = MSLe32(b, p);
    p += 4;
    if (p + vendorLen > end) return;
    p += vendorLen;
    if (p + 4 > end) return;
    NSUInteger count = MSLe32(b, p);
    p += 4;
    for (NSUInteger n = 0; n < count && p + 4 <= end; n++) {
        NSUInteger len = MSLe32(b, p);
        p += 4;
        if (p + len > end) break;
        NSString *entry = [[NSString alloc] initWithBytes:b + p length:len encoding:NSUTF8StringEncoding]
                          ?: MSDecodeText([NSData dataWithBytes:b + p length:len]);
        p += len;
        NSRange eq = [entry rangeOfString:@"="];
        if (eq.location == NSNotFound) continue;
        NSString *key = [[[entry substringToIndex:eq.location] uppercaseString] copy];
        NSString *value = [entry substringFromIndex:eq.location + 1];
        if ([key isEqualToString:@"TITLE"]) MMSET_FIELD(info.title, MSCleanTagText(value));
        else if ([key isEqualToString:@"ARTIST"]) MMSET_FIELD(info.artist, MSCleanTagText(value));
        else if ([key isEqualToString:@"ALBUM"]) MMSET_FIELD(info.album, MSCleanTagText(value));
        else if ([key isEqualToString:@"DATE"] || [key isEqualToString:@"YEAR"]) MMSET_FIELD(info.year, MSCleanTagText(value));
        else if ([key isEqualToString:@"GENRE"]) MMSET_FIELD(info.genre, MSCleanTagText(value));
        else if (([key isEqualToString:@"LYRICS"] || [key isEqualToString:@"UNSYNCEDLYRICS"]) && !info.embeddedLyrics) {
            info.embeddedLyrics = value;
        }
    }
}

static void MSReadFlac(MSTrackMetadata *info, const uint8_t *b, NSUInteger limit) {
    NSUInteger pos = 4;
    while (pos + 4 <= limit) {
        uint8_t header = b[pos];
        BOOL isLast = (header & 0x80) != 0;
        int type = header & 0x7F;
        NSUInteger len = ((NSUInteger)b[pos + 1] << 16) | ((NSUInteger)b[pos + 2] << 8) | b[pos + 3];
        NSUInteger ds = pos + 4;
        NSUInteger de = ds + len;
        if (de > limit) de = limit;
        if (de < ds) break;
        if (type == 0 && de - ds >= 18) {
            NSUInteger sr = ((NSUInteger)b[ds + 10] << 12) | ((NSUInteger)b[ds + 11] << 4) | ((NSUInteger)b[ds + 12] >> 4);
            uint64_t total = ((uint64_t)(b[ds + 13] & 0x0F) << 32) | ((uint64_t)b[ds + 14] << 24)
                           | ((uint64_t)b[ds + 15] << 16) | ((uint64_t)b[ds + 16] << 8) | (uint64_t)b[ds + 17];
            if (sr > 0 && total > 0) info.durationSec = (double)total / (double)sr;
        } else if (type == 4) {
            MSParseVorbisComment(info, b, ds, de);
        } else if (type == 6 && !info.artworkData) {
            NSUInteger p = ds;
            if (p + 8 > de) { pos = de; if (isLast) break; continue; }
            p += 4;
            NSUInteger mimeLen = MSBe32(b, p);
            p += 4;
            if (p + mimeLen + 4 > de) { pos = de; if (isLast) break; continue; }
            p += mimeLen;
            NSUInteger descLen = MSBe32(b, p);
            p += 4;
            if (p + descLen + 16 + 4 > de) { pos = de; if (isLast) break; continue; }
            p += descLen + 16;
            NSUInteger dataLen = MSBe32(b, p);
            p += 4;
            if (dataLen > 0 && p + dataLen <= de) {
                info.artworkData = [NSData dataWithBytes:b + p length:dataLen];
            }
        }
        pos = de;
        if (isLast) break;
    }
}

static NSInteger MSFindBytes(const uint8_t *b, const char *s, NSUInteger from, NSUInteger to) {
    NSUInteger n = strlen(s);
    if (n == 0 || to < from || to - from < n) return -1;
    for (NSUInteger i = from; i + n <= to; i++) {
        if (memcmp(b + i, s, n) == 0) return (NSInteger)i;
    }
    return -1;
}

static void MSReadOgg(MSTrackMetadata *info, const uint8_t *b, NSUInteger limit) {
    NSUInteger scanEnd = MIN(limit, (NSUInteger)1024 * 1024);
    const char vorbisMagic[] = {0x03, 'v', 'o', 'r', 'b', 'i', 's'};
    NSInteger found = -1;
    if (scanEnd >= 7) {
        for (NSUInteger i = 0; i + 7 <= scanEnd; i++) {
            if (memcmp(b + i, vorbisMagic, 7) == 0) { found = (NSInteger)(i + 7); break; }
        }
    }
    if (found >= 0) {
        MSParseVorbisComment(info, b, (NSUInteger)found, limit);
        return;
    }
    NSInteger idx = MSFindBytes(b, "OpusTags", 0, scanEnd);
    if (idx >= 0) MSParseVorbisComment(info, b, (NSUInteger)idx + 8, limit);
}

static void MSParseMvhd(MSTrackMetadata *info, const uint8_t *b, NSUInteger p, NSUInteger end) {
    if (p + 4 > end) return;
    int version = b[p];
    if (version == 1) {
        if (p + 36 <= end) {
            uint32_t timescale = MSBe32(b, p + 20);
            uint64_t duration = MSBe64(b, p + 24);
            if (timescale > 0 && duration > 0) info.durationSec = (double)duration / (double)timescale;
        }
    } else if (p + 20 <= end) {
        uint32_t timescale = MSBe32(b, p + 12);
        uint32_t duration = MSBe32(b, p + 16);
        if (timescale > 0 && duration > 0) info.durationSec = (double)duration / (double)timescale;
    }
}

static void MSParseMp4Ilst(MSTrackMetadata *info, const uint8_t *b, NSUInteger start, NSUInteger end) {
    NSUInteger p = start;
    while (p + 8 <= end) {
        NSUInteger size = MSBe32(b, p);
        if (size < 8 || p + size > end) break;
        const uint8_t *name = b + p + 4;
        NSUInteger cs = p + 8;
        NSUInteger ce = p + size;
        NSUInteger q = cs;
        while (q + 16 <= ce) {
            NSUInteger dsize = MSBe32(b, q);
            if (dsize < 16 || q + dsize > ce) break;
            if (MSEqBytesAt(b, q + 4, "data", 4)) {
                uint32_t dataType = MSBe32(b, q + 8) & 0xFFFFFF;
                NSUInteger ps = q + 16, pe = q + dsize;
                if (pe > ps) {
                    NSData *payload = [NSData dataWithBytes:b + ps length:pe - ps];
                    if (name[0] == 0xA9 && memcmp(name + 1, "nam", 3) == 0) MMSET_FIELD(info.title, MSCleanTagText(MSDecodeText(payload)));
                    else if (name[0] == 0xA9 && memcmp(name + 1, "ART", 3) == 0) MMSET_FIELD(info.artist, MSCleanTagText(MSDecodeText(payload)));
                    else if (memcmp(name, "aART", 4) == 0) MMSET_FIELD(info.artist, MSCleanTagText(MSDecodeText(payload)));
                    else if (name[0] == 0xA9 && memcmp(name + 1, "alb", 3) == 0) MMSET_FIELD(info.album, MSCleanTagText(MSDecodeText(payload)));
                    else if (name[0] == 0xA9 && memcmp(name + 1, "day", 3) == 0) MMSET_FIELD(info.year, MSCleanTagText(MSDecodeText(payload)));
                    else if (name[0] == 0xA9 && memcmp(name + 1, "gen", 3) == 0) MMSET_FIELD(info.genre, MSCleanTagText(MSDecodeText(payload)));
                    else if (name[0] == 0xA9 && memcmp(name + 1, "lyr", 3) == 0) {
                        if (!info.embeddedLyrics) info.embeddedLyrics = MSDecodeText(payload);
                    } else if (memcmp(name, "covr", 4) == 0) {
                        if (!info.artworkData && (dataType == 13 || dataType == 14 || dataType == 0 || dataType == 27)) {
                            info.artworkData = payload;
                        }
                    }
                }
            }
            q += dsize;
        }
        p = ce;
    }
}

static void MSWalkMp4(MSTrackMetadata *info, const uint8_t *b, NSUInteger start, NSUInteger end, int depth) {
    if (depth > 8) return;
    NSUInteger p = start;
    while (p + 8 <= end) {
        uint64_t size = MSBe32(b, p);
        NSUInteger headerLen = 8;
        const uint8_t *type = b + p + 4;
        if (size == 1) {
            if (p + 16 > end) break;
            size = MSBe64(b, p + 8);
            headerLen = 16;
        } else if (size == 0) {
            size = end - p;
        }
        if (size < headerLen || p + size > end) break;
        NSUInteger cs = p + headerLen;
        NSUInteger ce = p + (NSUInteger)size;
        if (MSEqBytesAt(type, 0, "moov", 4) || MSEqBytesAt(type, 0, "udta", 4) ||
            MSEqBytesAt(type, 0, "trak", 4) || MSEqBytesAt(type, 0, "mdia", 4) ||
            MSEqBytesAt(type, 0, "minf", 4) || MSEqBytesAt(type, 0, "stbl", 4)) {
            MSWalkMp4(info, b, cs, ce, depth + 1);
        } else if (MSEqBytesAt(type, 0, "meta", 4)) {
            if (cs + 4 <= ce) MSWalkMp4(info, b, cs + 4, ce, depth + 1);
        } else if (MSEqBytesAt(type, 0, "ilst", 4)) {
            MSParseMp4Ilst(info, b, cs, ce);
        } else if (MSEqBytesAt(type, 0, "mvhd", 4)) {
            MSParseMvhd(info, b, cs, ce);
        }
        p = ce;
    }
}

static void MSReadWav(MSTrackMetadata *info, const uint8_t *b, NSUInteger limit) {
    if (limit < 12) return;
    NSUInteger p = 12;
    uint32_t sampleRate = 0, channels = 0, bits = 0, dataSize = 0;
    while (p + 8 <= limit) {
        NSUInteger size = MSLe32(b, p + 4);
        NSUInteger cs = p + 8;
        NSUInteger ce = cs + size;
        if (ce > limit) ce = limit;
        if (MSEqBytesAt(b, p, "fmt ", 4) && ce - cs >= 16) {
            channels = MSLe16(b, cs + 2);
            sampleRate = MSLe32(b, cs + 4);
            bits = MSLe16(b, cs + 14);
        } else if (MSEqBytesAt(b, p, "data", 4)) {
            dataSize = (uint32_t)size;
        } else if (MSEqBytesAt(b, p, "LIST", 4) && ce - cs >= 4 && MSEqBytesAt(b, cs, "INFO", 4)) {
            NSUInteger q = cs + 4;
            while (q + 8 <= ce) {
                NSUInteger subSize = MSLe32(b, q + 4);
                NSUInteger ss = q + 8;
                NSUInteger se = ss + subSize;
                if (se > ce) se = ce;
                if (se > ss) {
                    NSUInteger trimmedEnd = se;
                    while (trimmedEnd > ss && b[trimmedEnd - 1] == 0) trimmedEnd--;
                    if (trimmedEnd > ss) {
                        NSString *text = MSDecodeText([NSData dataWithBytes:b + ss length:trimmedEnd - ss]);
                        if (MSEqBytesAt(b, q, "INAM", 4)) MMSET_FIELD(info.title, MSCleanTagText(text));
                        else if (MSEqBytesAt(b, q, "IART", 4)) MMSET_FIELD(info.artist, MSCleanTagText(text));
                        else if (MSEqBytesAt(b, q, "IPRD", 4)) MMSET_FIELD(info.album, MSCleanTagText(text));
                        else if (MSEqBytesAt(b, q, "ICRD", 4)) MMSET_FIELD(info.year, MSCleanTagText(text));
                        else if (MSEqBytesAt(b, q, "IGNR", 4)) MMSET_FIELD(info.genre, MSCleanTagText(text));
                    }
                }
                q = ss + subSize + (subSize & 1);
            }
        }
        p = cs + size + (size & 1);
    }
    if (sampleRate > 0 && channels > 0 && bits > 0 && dataSize > 0) {
        double bytesPerSec = (double)sampleRate * (double)channels * (double)bits / 8.0;
        if (bytesPerSec > 0) info.durationSec = (double)dataSize / bytesPerSec;
    }
}

static int MSSampleRateFromIndex(int version, int index) {
    static const int v1[3] = {44100, 48000, 32000};
    static const int v2[3] = {22050, 24000, 16000};
    static const int v0[3] = {11025, 12000, 8000};
    if (index < 0 || index >= 3) return 0;
    if (version == 1) return v1[index];
    if (version == 2) return v2[index];
    return v0[index];
}
static int MSBitrateFromIndex(int version, int layer, int index) {
    static const int l1[15] = {0, 32, 64, 96, 128, 160, 192, 224, 256, 288, 320, 352, 384, 416, 448};
    static const int l2[15] = {0, 32, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320, 384};
    static const int l3[15] = {0, 32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320};
    static const int l1low[15] = {0, 32, 48, 56, 64, 80, 96, 112, 128, 144, 160, 176, 192, 224, 256};
    static const int l23low[15] = {0, 8, 16, 24, 32, 40, 48, 56, 64, 80, 96, 112, 128, 144, 160};
    if (index <= 0 || index >= 15) return 0;
    if (version == 1) {
        if (layer == 1) return l1[index];
        if (layer == 2) return l2[index];
        return l3[index];
    }
    if (layer == 1) return l1low[index];
    return l23low[index];
}

static double MSEstimateMp3Duration(const uint8_t *head, NSUInteger headLen, NSUInteger audioStart,
                                    NSUInteger fileSize, const uint8_t *endBytes, NSUInteger endLen) {
    NSUInteger audioEnd = fileSize;
    if (endLen >= 128) {
        NSUInteger base = endLen - 128;
        if (endBytes[base] == 'T' && endBytes[base + 1] == 'A' && endBytes[base + 2] == 'G') audioEnd -= 128;
    }
    if (audioStart >= audioEnd) return 0.0;
    NSUInteger want = MIN(audioEnd - audioStart, (NSUInteger)512 * 1024);
    if (audioStart >= headLen || want < 4) return 0.0;
    NSUInteger end = MIN(headLen, audioStart + want);
    NSInteger frameAt = -1;
    for (NSUInteger i = audioStart; i + 4 <= end; i++) {
        if (head[i] == 0xFF && (head[i + 1] & 0xE0) == 0xE0) {
            int versionBits = (head[i + 1] >> 3) & 3;
            int layerBits = (head[i + 1] >> 1) & 3;
            int bitrateIndex = (head[i + 2] >> 4) & 0x0F;
            int rateIndex = (head[i + 2] >> 2) & 3;
            if (versionBits != 1 && layerBits != 0 && bitrateIndex != 0 && bitrateIndex != 15 && rateIndex != 3) {
                frameAt = (NSInteger)i;
                break;
            }
        }
    }
    if (frameAt < 0 || (NSUInteger)frameAt + 4 > end) return 0.0;
    NSUInteger f = (NSUInteger)frameAt;
    int versionBits = (head[f + 1] >> 3) & 3;
    int layerBits = (head[f + 1] >> 1) & 3;
    int version = versionBits == 3 ? 1 : (versionBits == 2 ? 2 : 0);
    int layer = 4 - layerBits;
    int bitrateIndex = (head[f + 2] >> 4) & 0x0F;
    int rateIndex = (head[f + 2] >> 2) & 3;
    int sampleRate = MSSampleRateFromIndex(version, rateIndex);
    int bitrate = MSBitrateFromIndex(version, layer, bitrateIndex);
    int samplesPerFrame = layer == 1 ? 384 : ((layer == 3 && version != 1) ? 576 : 1152);

    for (NSUInteger j = f; j + 12 < end && j < f + 220; j++) {
        BOOL xing = head[j] == 'X' && head[j + 1] == 'i' && head[j + 2] == 'n' && head[j + 3] == 'g';
        BOOL infoTag = head[j] == 'I' && head[j + 1] == 'n' && head[j + 2] == 'f' && head[j + 3] == 'o';
        if (xing || infoTag) {
            uint32_t flags = MSBe32(head, j + 4);
            NSUInteger pos = j + 8;
            if ((flags & 1) && pos + 4 <= end) {
                uint32_t frames = MSBe32(head, pos);
                if (sampleRate > 0 && frames > 0) {
                    return (double)frames * (double)samplesPerFrame / (double)sampleRate;
                }
            }
            break;
        }
    }
    if (bitrate > 0) {
        return (double)(audioEnd - audioStart) * 8.0 / ((double)bitrate * 1000.0);
    }
    return 0.0;
}

@implementation MSTagReader
+ (NSString *)sniffCodec:(NSString *)ext {
    NSString *e = [ext lowercaseString];
    if ([e isEqualToString:@"mp3"]) return @"MP3";
    if ([e isEqualToString:@"flac"]) return @"FLAC";
    if ([e isEqualToString:@"wav"]) return @"WAV";
    if ([e isEqualToString:@"m4a"] || [e isEqualToString:@"m4b"] || [e isEqualToString:@"mp4"]) return @"AAC / M4A";
    if ([e isEqualToString:@"aac"]) return @"AAC";
    if ([e isEqualToString:@"ogg"] || [e isEqualToString:@"oga"]) return @"OGG";
    if ([e isEqualToString:@"opus"]) return @"OPUS";
    if ([e isEqualToString:@"wma"]) return @"WMA";
    if ([e isEqualToString:@"ape"]) return @"APE";
    if ([e isEqualToString:@"wv"]) return @"WavPack";
    if ([e isEqualToString:@"aiff"] || [e isEqualToString:@"aif"]) return @"AIFF";
    if ([e isEqualToString:@"caf"]) return @"CAF";
    return @"AUDIO";
}

+ (MSTrackMetadata *)read:(NSString *)path {
    MSTrackMetadata *info = [[MSTrackMetadata alloc] init];
    NSString *name = [path lastPathComponent];
    NSString *ext = MSExtOf(name);
    info.codec = [self sniffCodec:ext];
    NSDictionary *attrs = [[NSFileManager defaultManager] attributesOfItemAtPath:path error:NULL];
    long long fileSizeLL = [attrs[NSFileSize] longLongValue];
    if (fileSizeLL <= 0) { info.title = MSStemOf(name); return info; }
    NSUInteger fileSize = (NSUInteger)fileSizeLL;

    NSData *data = nil;
    NSData *endData = nil;
    if (fileSizeLL <= 64LL * 1024 * 1024) {
        data = [NSData dataWithContentsOfFile:path];
        if (!data) { info.title = MSStemOf(name); return info; }
        NSUInteger n = [data length];
        NSUInteger tail = MIN(n, (NSUInteger)160 * 1024);
        endData = [data subdataWithRange:NSMakeRange(n - tail, tail)];
    } else {
        NSFileHandle *fh = [NSFileHandle fileHandleForReadingAtPath:path];
        if (!fh) { info.title = MSStemOf(name); return info; }
        data = [fh readDataOfLength:16 * 1024 * 1024];
        @try {
            [fh seekToFileOffset:(unsigned long long)MAX(0LL, fileSizeLL - 160LL * 1024)];
            endData = [fh readDataOfLength:160 * 1024];
        } @catch (NSException *e) { endData = [NSData data]; }
        [fh closeFile];
    }
    const uint8_t *b = (const uint8_t *)[data bytes];
    NSUInteger n = [data length];
    NSUInteger limit = MIN(n, kMaxTagRead);
    const uint8_t *eb = (const uint8_t *)[endData bytes];
    NSUInteger en = [endData length];
    BOOL parsedSpecific = NO;

    if (n >= 4 && MSEqBytesAt(b, 0, "fLaC", 4)) { MSReadFlac(info, b, limit); parsedSpecific = YES; }
    else if (n >= 4 && MSEqBytesAt(b, 0, "OggS", 4)) { MSReadOgg(info, b, limit); parsedSpecific = YES; }
    else if (n >= 4 && MSEqBytesAt(b, 0, "RIFF", 4)) { MSReadWav(info, b, limit); parsedSpecific = YES; }
    else if (n >= 8 && MSEqBytesAt(b, 4, "ftyp", 4)) { MSWalkMp4(info, b, 0, limit, 0); parsedSpecific = YES; }

    NSUInteger audioStart = 0;
    if (n >= 10 && b[0] == 'I' && b[1] == 'D' && b[2] == '3') {
        NSUInteger tagSize = MSSyncsafe32(b, 6);
        audioStart = 10 + tagSize + ((b[5] & 0x10) ? 10 : 0);
        if (audioStart > fileSize) audioStart = fileSize;
        MSReadId3v2(info, b, n);
    }
    if (!parsedSpecific && [ext isEqualToString:@"mp3"]) {
        info.codec = @"MP3";
        if (info.durationSec <= 0) {
            info.durationSec = MSEstimateMp3Duration(b, n, audioStart, fileSize, eb, en);
        }
    }
    MSReadId3v1(info, eb, en);
    if (!info.artworkData && ([ext isEqualToString:@"ape"] || [ext isEqualToString:@"wv"])) {
        MSReadApeTag(info, eb, en);
    }
    if ([info.title length] == 0) info.title = MSStemOf(name);
    info.title = MSCleanTagText(info.title);
    info.artist = MSCleanTagText(info.artist);
    info.album = MSCleanTagText(info.album);
    info.year = MSCleanTagText(info.year);
    info.genre = MSCleanTagText(info.genre);
    if (info.embeddedLyrics) {
        NSString *lrc = [info.embeddedLyrics stringByReplacingOccurrencesOfString:@"\r\n" withString:@"\n"];
        NSString *cleaned = MSCleanTagText(lrc);
        if ([cleaned length] == 0) info.embeddedLyrics = nil;
    }
    return info;
}

+ (BOOL)makeCleanMp3From:(NSString *)sourcePath to:(NSString *)destPath {
    NSData *data = [NSData dataWithContentsOfFile:sourcePath];
    if (!data) return NO;
    const uint8_t *b = (const uint8_t *)[data bytes];
    NSUInteger n = [data length];
    NSUInteger start = 0;
    if (n >= 10 && b[0] == 'I' && b[1] == 'D' && b[2] == '3') {
        NSUInteger tagSize = MSSyncsafe32(b, 6);
        start = 10 + tagSize + ((b[5] & 0x10) ? 10 : 0);
        if (start > n) return NO;
    }
    NSUInteger end = n;
    if (end >= 128 && b[end - 128] == 'T' && b[end - 127] == 'A' && b[end - 126] == 'G') end -= 128;
    if (end <= start + 1024) return NO;
    NSData *out = [data subdataWithRange:NSMakeRange(start, end - start)];
    return MSWriteDataToFile(out, destPath);
}
@end
