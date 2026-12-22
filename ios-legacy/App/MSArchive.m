#import "MSArchive.h"
#import "MSUtilities.h"
#include <zlib.h>
#include <string.h>

static uint16_t msRead16(const unsigned char *p) {
    return (uint16_t)p[0] | ((uint16_t)p[1] << 8);
}
static uint32_t msRead32(const unsigned char *p) {
    return (uint32_t)p[0] | ((uint32_t)p[1] << 8) | ((uint32_t)p[2] << 16) | ((uint32_t)p[3] << 24);
}

BOOL MSOpenAudioArchive(NSString *archivePath, NSString *destinationDir, NSError **error) {
    NSData *data = [NSData dataWithContentsOfFile:archivePath options:NSDataReadingMappedIfSafe error:error];
    if (!data) return NO;
    const unsigned char *bytes = (const unsigned char *)[data bytes];
    NSUInteger length = [data length];
    if (length < 22) {
        if (error) *error = [NSError errorWithDomain:@"MAKASOUNDER" code:2 userInfo:@{NSLocalizedDescriptionKey: @"ZIP 文件不完整。"}];
        return NO;
    }
    NSUInteger eocd = length - 22;
    while (eocd > 0 && !(bytes[eocd] == 'P' && bytes[eocd + 1] == 'K' && bytes[eocd + 2] == 5 && bytes[eocd + 3] == 6)) eocd--;
    if (bytes[eocd] != 'P' || eocd + 22 > length) {
        if (error) *error = [NSError errorWithDomain:@"MAKASOUNDER" code:3 userInfo:@{NSLocalizedDescriptionKey: @"不是有效的 ZIP 压缩包。"}];
        return NO;
    }
    uint16_t count = msRead16(bytes + eocd + 10);
    uint32_t centralOffset = msRead32(bytes + eocd + 16);
    uint32_t centralSize = msRead32(bytes + eocd + 12);
    if (count == 0xffff || centralOffset == 0xffffffff || centralSize == 0xffffffff ||
        (uint64_t)centralOffset + centralSize > length) {
        if (error) *error = [NSError errorWithDomain:@"MAKASOUNDER" code:4 userInfo:@{NSLocalizedDescriptionKey: @"暂不支持 ZIP64 压缩包，请改用普通 ZIP。"}];
        return NO;
    }
    NSFileManager *fm = [NSFileManager defaultManager];
    if (![fm createDirectoryAtPath:destinationDir withIntermediateDirectories:YES attributes:nil error:error]) return NO;
    NSUInteger cursor = centralOffset, end = centralOffset + centralSize;
    NSUInteger audioCount = 0;
    for (uint32_t i = 0; i < count; i++) {
        if (cursor + 46 > end || msRead32(bytes + cursor) != 0x02014b50) {
            if (error) *error = [NSError errorWithDomain:@"MAKASOUNDER" code:5 userInfo:@{NSLocalizedDescriptionKey: @"ZIP 目录损坏。"}];
            return NO;
        }
        uint16_t flags = msRead16(bytes + cursor + 8);
        uint16_t method = msRead16(bytes + cursor + 10);
        uint32_t compressedSize = msRead32(bytes + cursor + 20);
        uint32_t uncompressedSize = msRead32(bytes + cursor + 24);
        uint16_t nameLen = msRead16(bytes + cursor + 28);
        uint16_t extraLen = msRead16(bytes + cursor + 30);
        uint16_t commentLen = msRead16(bytes + cursor + 32);
        uint32_t localOffset = msRead32(bytes + cursor + 42);
        if (compressedSize == 0xffffffff || uncompressedSize == 0xffffffff || localOffset == 0xffffffff ||
            (uint64_t)cursor + 46 + nameLen + extraLen + commentLen > end) {
            if (error) *error = [NSError errorWithDomain:@"MAKASOUNDER" code:6 userInfo:@{NSLocalizedDescriptionKey: @"暂不支持 ZIP64 压缩包，请改用普通 ZIP。"}];
            return NO;
        }
        const unsigned char *nameBytes = bytes + cursor + 46;
        NSString *name = [[NSString alloc] initWithBytes:nameBytes length:nameLen encoding:NSUTF8StringEncoding];
        if (!name) name = [[NSString alloc] initWithBytes:nameBytes length:nameLen encoding:NSISOLatin1StringEncoding];
        cursor += 46 + nameLen + extraLen + commentLen;
        if (!name || [name length] == 0 || [name hasPrefix:@"/"] || [name rangeOfString:@"../"].location != NSNotFound ||
            [name rangeOfString:@"/../"].location != NSNotFound || [name hasSuffix:@"/.."] ||
            uncompressedSize > 1024ULL * 1024 * 1024 || compressedSize > 1024ULL * 1024 * 1024) continue;
        BOOL audio = MSIsSupportedAudioName(name);
        BOOL lrc = [[MSExtOf(name) lowercaseString] isEqualToString:@"lrc"];
        if (!audio && !lrc) continue;
        if ((flags & 1) || (method != 0 && method != 8) ||
            (uint64_t)localOffset + 30 > length || msRead32(bytes + localOffset) != 0x04034b50) {
            if (error) *error = [NSError errorWithDomain:@"MAKASOUNDER" code:7 userInfo:@{NSLocalizedDescriptionKey: @"压缩包包含加密或不受支持的文件，请改用普通 ZIP。"}];
            return NO;
        }
        uint16_t localNameLen = msRead16(bytes + localOffset + 26);
        uint16_t localExtraLen = msRead16(bytes + localOffset + 28);
        NSUInteger dataOffset = (NSUInteger)localOffset + 30 + localNameLen + localExtraLen;
        if ((uint64_t)dataOffset + compressedSize > length) {
            if (error) *error = [NSError errorWithDomain:@"MAKASOUNDER" code:8 userInfo:@{NSLocalizedDescriptionKey: @"ZIP 文件数据损坏。"}];
            return NO;
        }
        NSMutableData *output = [NSMutableData dataWithLength:uncompressedSize];
        if (method == 0) {
            if (compressedSize != uncompressedSize) continue;
            memcpy([output mutableBytes], bytes + dataOffset, uncompressedSize);
        } else {
            z_stream stream;
            memset(&stream, 0, sizeof(stream));
            stream.next_in = (Bytef *)(bytes + dataOffset);
            stream.avail_in = compressedSize;
            stream.next_out = (Bytef *)[output mutableBytes];
            stream.avail_out = uncompressedSize;
            if (inflateInit2(&stream, -MAX_WBITS) != Z_OK) {
                if (error) *error = [NSError errorWithDomain:@"MAKASOUNDER" code:9 userInfo:@{NSLocalizedDescriptionKey: @"无法初始化 ZIP 解压器。"}];
                return NO;
            }
            int status = inflate(&stream, Z_FINISH);
            inflateEnd(&stream);
            if (status != Z_STREAM_END || stream.total_out != uncompressedSize) {
                if (error) *error = [NSError errorWithDomain:@"MAKASOUNDER" code:10 userInfo:@{NSLocalizedDescriptionKey: @"ZIP 解压失败，文件可能损坏。"}];
                return NO;
            }
        }
        NSString *target = [destinationDir stringByAppendingPathComponent:name];
        if (![fm createDirectoryAtPath:[target stringByDeletingLastPathComponent] withIntermediateDirectories:YES attributes:nil error:error] ||
            ![output writeToFile:target options:NSDataWritingAtomic error:error]) return NO;
        if (audio) audioCount++;
    }
    if (audioCount == 0) {
        if (error) *error = [NSError errorWithDomain:@"MAKASOUNDER" code:11 userInfo:@{NSLocalizedDescriptionKey: @"压缩包里没有可识别的音频文件。"}];
        return NO;
    }
    return YES;
}
