#import <Foundation/Foundation.h>

NSError *MSMakeError(NSString *message);

@interface MSTrack : NSObject
@property (nonatomic, copy) NSString *path;
@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy) NSString *artist;
@property (nonatomic, copy) NSString *album;
@property (nonatomic, copy) NSString *year;
@property (nonatomic, copy) NSString *genre;
@property (nonatomic, copy) NSString *codec;
@property (nonatomic, assign) double durationSec;
@property (nonatomic, assign) BOOL hasArtwork;
@property (nonatomic, assign) BOOL isOnline;
@property (nonatomic, copy) NSString *onlineTrackId;
@property (nonatomic, copy) NSString *onlineUrl;
@property (nonatomic, copy) NSString *onlineExt;

- (NSString *)displayTitle;
- (NSString *)displayArtist;
- (BOOL)isOnlineTrack;
- (NSString *)identity;
+ (MSTrack *)fromLocalFile:(NSString *)path;
+ (MSTrack *)fromOnline:(id)onlineTrack serverUrl:(NSString *)serverUrl;
- (NSDictionary *)dictionary;
+ (MSTrack *)fromDictionary:(NSDictionary *)d;
@end

@interface MSOnlineTrack : NSObject
@property (nonatomic, copy) NSString *trackId;
@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy) NSString *artist;
@property (nonatomic, copy) NSString *album;
@property (nonatomic, copy) NSString *duration;
@property (nonatomic, copy) NSString *downloadUrl;
@property (nonatomic, copy) NSString *streamUrl;
@property (nonatomic, copy) NSString *ext;
@property (nonatomic, assign) BOOL hasLyrics;
@property (nonatomic, assign) BOOL hasArtwork;
- (NSString *)displayLine;
+ (MSOnlineTrack *)fromDictionary:(NSDictionary *)json;
@end

@interface MSLyricVersion : NSObject
@property (nonatomic, copy) NSString *versionId;
@property (nonatomic, copy) NSString *track;
@property (nonatomic, copy) NSString *author;
@property (nonatomic, assign) NSInteger likes;
@property (nonatomic, assign) long long created;
- (NSString *)displayLine;
+ (MSLyricVersion *)fromDictionary:(NSDictionary *)json;
@end
