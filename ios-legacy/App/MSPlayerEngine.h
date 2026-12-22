#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <AVFoundation/AVFoundation.h>
#import "MSModels.h"
#import "MSLyrics.h"
#import "MSOnlineService.h"
#import "MSTagReader.h"
#import "MSSettings.h"

@protocol MSPlayerEngineListener <NSObject>
@optional
- (void)playerStateChanged;
- (void)playerTrackChanged;
- (void)playerLyricsChanged;
- (void)playerProgressChangedPosition:(double)position duration:(double)duration;
- (void)playerError:(NSString *)message;
@end

/// 播放引擎：与 Android / iOS Swift 版采用同一播放核心设计。
/// 回退链：AVPlayer → 清理 ID3 标签临时副本重试 → AVAudioPlayer（系统解码器）。
@interface MSPlayerEngine : NSObject <AVAudioPlayerDelegate>

+ (instancetype)shared;

@property (nonatomic, strong) MSOnlineService *online;
@property (nonatomic, strong) MSSettings *settings;
@property (nonatomic, strong) NSMutableArray<MSTrack *> *playlist;
@property (nonatomic, assign) NSInteger currentIndex;
@property (nonatomic, assign) BOOL isPlaying;
@property (nonatomic, assign) BOOL isLoadingTrack;
@property (nonatomic, assign) double position;
@property (nonatomic, assign) double duration;
@property (nonatomic, strong) UIImage *artwork;
@property (nonatomic, strong) MSLyrics *lyrics;
@property (nonatomic, strong) MSTrackMetadata *currentMetadata;
@property (nonatomic, copy) NSString *statusText;
@property (nonatomic, assign) NSInteger playMode;
@property (nonatomic, assign) NSInteger sortMode;
@property (nonatomic, strong) NSMutableArray *recentHistory;
@property (nonatomic, copy) void (^onEmptyPlaylistPlay)(void);

- (void)addListener:(id<MSPlayerEngineListener>)listener;
- (void)removeListener:(id<MSPlayerEngineListener>)listener;

- (MSTrack *)currentTrack;
- (NSString *)currentTitle;
- (NSString *)currentArtist;
- (NSString *)currentAlbum;
- (NSString *)currentLyricText;
- (double)currentPositionSec;
- (double)currentDurationSec;

- (void)setPlaylist:(NSArray<MSTrack *> *)tracks autoplay:(BOOL)autoplay;
- (void)loadOnlineLibrary:(NSArray<MSOnlineTrack *> *)allTracks startAt:(NSInteger)startAt;
- (void)addTracks:(NSArray<MSTrack *> *)tracks autoplayIfEmpty:(BOOL)autoplayIfEmpty;
- (void)removeAllTracks;
- (void)restorePlaylist:(NSArray<MSTrack *> *)tracks;
- (void)loadPlaylistFromDisk;

- (void)playIndex:(NSInteger)index manual:(BOOL)manual;
- (void)playStreamTrack:(MSOnlineTrack *)ot;
- (void)playNextManual;
- (void)playPrev;
- (void)playNextAuto;
- (void)togglePlayPause;
- (void)pause;
- (void)resume;
- (void)stopPlaybackInternal;
- (void)seekTo:(double)seconds;
- (void)setVolumePercent:(NSInteger)percent;

- (void)cyclePlayMode;
- (void)setPlayMode:(NSInteger)mode;
- (void)cycleSortMode;
- (void)setSortMode:(NSInteger)mode;

- (NSString *)findSidecarTextForAudio:(NSString *)audioPath name:(NSString *)name;
- (void)reloadLyricsForCurrent;
- (NSString *)saveLrc:(NSString *)content;
- (void)applyLyricsText:(NSString *)text sourceName:(NSString *)sourceName;

- (void)updateServerUrl:(NSString *)url;
- (void)ensureServer:(NSString *)url;
- (void)performLogin:(NSString *)user password:(NSString *)password
          completion:(void (^)(NSString *message, BOOL ok))completion;
- (void)performRegister:(NSString *)user password:(NSString *)password
             completion:(void (^)(NSString *message, BOOL ok))completion;
- (void)testConnection:(void (^)(NSString *message, BOOL ok))completion;
- (void)logout;
- (void)setStatus:(NSString *)text;
- (void)clearStatus;
@end
