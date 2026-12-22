#import <Foundation/Foundation.h>

@interface MSLyricLine : NSObject
@property (nonatomic, assign) NSInteger timeMs;
@property (nonatomic, copy) NSString *text;
+ (MSLyricLine *)lineWithTime:(NSInteger)ms text:(NSString *)text;
@end

typedef struct {
    BOOL timed;
    NSInteger offsetMs;
} MSLrcInfo;

NSArray<MSLyricLine *> *MSParseLrc(NSString *text, MSLrcInfo *outInfo);
NSString *MSFormatTimestamp(NSInteger timeMs);
NSArray<NSString *> *MSSplitPlainLyricLines(NSString *text);

/// 歌词服务：回退链 内嵌同步歌词 → 同名 .lrc → 标题 .lrc → 内嵌纯文本。
@interface MSLyrics : NSObject
@property (nonatomic, readonly) NSArray<MSLyricLine *> *lines;
@property (nonatomic, readonly) NSString *rawText;
@property (nonatomic, readonly) NSString *source;
@property (nonatomic, assign) BOOL timed;
- (void)clear;
- (BOOL)loadTextForOnline:(NSString *)text;
- (BOOL)loadForTrack:(NSString *)audioPath titleTag:(NSString *)titleTag
       embeddedText:(NSString *)embeddedText
             finder:(NSString *(^)(NSString *audioPath, NSString *name))finder;
- (NSInteger)indexAtMs:(NSInteger)positionMs;
- (MSLyricLine *)currentLineAt:(double)seconds;
- (BOOL)hasAny;
- (void)copyFrom:(MSLyrics *)other;
- (void)setSource:(NSString *)s;
- (void)setRawText:(NSString *)t;
@end
