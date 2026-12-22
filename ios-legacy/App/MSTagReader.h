#import <Foundation/Foundation.h>

@interface MSTrackMetadata : NSObject
@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy) NSString *artist;
@property (nonatomic, copy) NSString *album;
@property (nonatomic, copy) NSString *year;
@property (nonatomic, copy) NSString *genre;
@property (nonatomic, copy) NSString *codec;
@property (nonatomic, assign) double durationSec;
@property (nonatomic, strong) NSData *artworkData;
@property (nonatomic, copy) NSString *embeddedLyrics;
@end

/// 内置轻量元数据解析器（参照实现 src/metadata.cpp 与 Android/Swift 版）：
/// ID3v2.2/2.3/2.4（APIC/PIC/USLT/SYLT/ID3v1）、FLAC、Ogg Vorbis、Opus、MP4/M4A、WAV、APEv2。
@interface MSTagReader : NSObject
+ (MSTrackMetadata *)read:(NSString *)path;
+ (NSString *)sniffCodec:(NSString *)ext;
+ (BOOL)makeCleanMp3From:(NSString *)sourcePath to:(NSString *)destPath;
@end
