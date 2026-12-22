#import "MSPlayerEngine.h"
#import "MSPlaybackLogic.h"
#import "MSUtilities.h"
#import "MSTagReader.h"
#import <MediaPlayer/MediaPlayer.h>
#import <AVFoundation/AVFoundation.h>
#import <objc/runtime.h>

@interface MSPlayerEngine () {
    AVPlayer *_avPlayer;
    AVPlayerItem *_avItem;
    id _endObserver;
    AVAudioPlayer *_audioPlayer;
    NSTimer *_progressTimer;
    NSInteger _loadGen;
    NSString *_currentFilePath;
    NSString *_fallbackPath;
    BOOL _allowFallbackNow;
    NSString *_lastOnlineTemp;
    MSTrack *_activeStreamTrack;
    NSHashTable *_listeners;
    BOOL _observingStatus;
}
@end

static void MSRunOnMain(void (^block)(void)) {
    if ([NSThread isMainThread]) block();
    else dispatch_async(dispatch_get_main_queue(), block);
}

static NSString *MSLocalPathFromTrackPath(NSString *path) {
    if ([path hasPrefix:@"file://"]) {
        NSURL *u = [NSURL URLWithString:path];
        if (u.path) return u.path;
    }
    return path ?: @"";
}

@implementation MSPlayerEngine

+ (instancetype)shared {
    static MSPlayerEngine *obj = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ obj = [[MSPlayerEngine alloc] init]; });
    return obj;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _listeners = [NSHashTable weakObjectsHashTable];
        _settings = [MSSettings shared];
        _online = [[MSOnlineService alloc] init];
        _playlist = [NSMutableArray array];
        _recentHistory = [NSMutableArray array];
        _currentIndex = -1;
        _lyrics = [[MSLyrics alloc] init];
        _statusText = @"";
        _playMode = [_settings playMode];
        _sortMode = [_settings sortMode];
        [_online setServer:[_settings serverUrl]];
        if ([[_settings serverToken] length] > 0) {
            [_online setToken:[_settings serverToken]];
            [_online setUsername:[_settings serverUser]];
        }
        [self setupAudioSession];
        [self setupRemoteCommands];
        NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
        [nc addObserver:self selector:@selector(handleInterruption:) name:AVAudioSessionInterruptionNotification object:nil];
        [nc addObserver:self selector:@selector(handleRouteChange:) name:AVAudioSessionRouteChangeNotification object:nil];
    }
    return self;
}

- (void)addListener:(id<MSPlayerEngineListener>)listener {
    if (listener) [_listeners addObject:listener];
}
- (void)removeListener:(id<MSPlayerEngineListener>)listener {
    if (listener) [_listeners removeObject:listener];
}

- (void)setupAudioSession {
    AVAudioSession *session = [AVAudioSession sharedInstance];
    [session setCategory:AVAudioSessionCategoryPlayback error:NULL];
    [session setActive:YES error:NULL];
}

- (void)setupRemoteCommands {
    __weak MSPlayerEngine *weakSelf = self;
    if (NSClassFromString(@"MPRemoteCommandCenter")) {
        MPRemoteCommandCenter *center = [MPRemoteCommandCenter sharedCommandCenter];
        center.playCommand.enabled = YES;
        [center.playCommand addTargetWithHandler:^MPRemoteCommandHandlerStatus(MPRemoteCommandEvent *event) {
            dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf resume]; });
            return MPRemoteCommandHandlerStatusSuccess;
        }];
        center.pauseCommand.enabled = YES;
        [center.pauseCommand addTargetWithHandler:^MPRemoteCommandHandlerStatus(MPRemoteCommandEvent *event) {
            dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf pause]; });
            return MPRemoteCommandHandlerStatusSuccess;
        }];
        center.togglePlayPauseCommand.enabled = YES;
        [center.togglePlayPauseCommand addTargetWithHandler:^MPRemoteCommandHandlerStatus(MPRemoteCommandEvent *event) {
            dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf togglePlayPause]; });
            return MPRemoteCommandHandlerStatusSuccess;
        }];
        center.nextTrackCommand.enabled = YES;
        [center.nextTrackCommand addTargetWithHandler:^MPRemoteCommandHandlerStatus(MPRemoteCommandEvent *event) {
            dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf playNextManual]; });
            return MPRemoteCommandHandlerStatusSuccess;
        }];
        center.previousTrackCommand.enabled = YES;
        [center.previousTrackCommand addTargetWithHandler:^MPRemoteCommandHandlerStatus(MPRemoteCommandEvent *event) {
            dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf playPrev]; });
            return MPRemoteCommandHandlerStatusSuccess;
        }];
    }
    [[UIApplication sharedApplication] beginReceivingRemoteControlEvents];
}

- (BOOL)canBecomeFirstResponder { return YES; }

- (void)updateNowPlaying {
    NSMutableDictionary *info = [NSMutableDictionary dictionary];
    MSTrack *t = [self currentTrack];
    if (t) {
        info[MPMediaItemPropertyTitle] = [t displayTitle] ?: @"";
        info[MPMediaItemPropertyArtist] = [t displayArtist] ?: @"";
    }
    info[MPMediaItemPropertyPlaybackDuration] = @(_duration);
    info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = @(_position);
    info[MPNowPlayingInfoPropertyPlaybackRate] = @(_isPlaying ? 1.0 : 0.0);
    if (_artwork) {
        @try {
            MPMediaItemArtwork *art = [[MPMediaItemArtwork alloc] initWithImage:_artwork];
            info[MPMediaItemPropertyArtwork] = art;
        } @catch (NSException *e) {}
    }
    [MPNowPlayingInfoCenter defaultCenter].nowPlayingInfo = info;
}

- (void)handleInterruption:(NSNotification *)note {
    NSDictionary *ui = note.userInfo;
    NSUInteger rawType = [ui[AVAudioSessionInterruptionTypeKey] unsignedIntegerValue];
    if (rawType == AVAudioSessionInterruptionTypeBegan) {
        if (_isPlaying) [self pause];
    } else if (rawType == AVAudioSessionInterruptionTypeEnded) {
        NSUInteger rawOpts = [ui[AVAudioSessionInterruptionOptionKey] unsignedIntegerValue];
        if (rawOpts & AVAudioSessionInterruptionOptionShouldResume) {
            [[AVAudioSession sharedInstance] setActive:YES error:NULL];
            [self resume];
        }
    }
}

- (void)handleRouteChange:(NSNotification *)note {
    NSUInteger reason = [note.userInfo[AVAudioSessionRouteChangeReasonKey] unsignedIntegerValue];
    if (reason == AVAudioSessionRouteChangeReasonOldDeviceUnavailable) {
        if (_isPlaying) [self pause];
    }
}

// ---------------------------------------------------------------- notifications

- (void)notifyState {
    MSRunOnMain(^{
        for (id obj in [self->_listeners allObjects]) {
            if ([obj respondsToSelector:@selector(playerStateChanged)]) [obj playerStateChanged];
        }
    });
}
- (void)notifyTrack {
    MSRunOnMain(^{
        for (id obj in [self->_listeners allObjects]) {
            if ([obj respondsToSelector:@selector(playerTrackChanged)]) [obj playerTrackChanged];
        }
    });
}
- (void)notifyLyrics {
    MSRunOnMain(^{
        for (id obj in [self->_listeners allObjects]) {
            if ([obj respondsToSelector:@selector(playerLyricsChanged)]) [obj playerLyricsChanged];
        }
    });
}
- (void)notifyProgress {
    double pos = _position, dur = _duration;
    MSRunOnMain(^{
        for (id obj in [self->_listeners allObjects]) {
            if ([obj respondsToSelector:@selector(playerProgressChangedPosition:duration:)])
                [obj playerProgressChangedPosition:pos duration:dur];
        }
    });
}
- (void)notifyError:(NSString *)msg {
    NSString *m = [msg copy];
    MSRunOnMain(^{
        for (id obj in [self->_listeners allObjects]) {
            if ([obj respondsToSelector:@selector(playerError:)]) [obj playerError:m];
        }
    });
}

// ---------------------------------------------------------------- getters

- (MSTrack *)currentTrack {
    if (_activeStreamTrack) return _activeStreamTrack;
    if (_currentIndex < 0 || _currentIndex >= (NSInteger)[_playlist count]) return nil;
    return _playlist[(NSUInteger)_currentIndex];
}
- (NSString *)currentTitle {
    MSTrack *t = [self currentTrack];
    return t ? [t displayTitle] : @"";
}
- (NSString *)currentArtist {
    MSTrack *t = [self currentTrack];
    return t ? [t displayArtist] : @"";
}
- (NSString *)currentAlbum {
    MSTrack *t = [self currentTrack];
    return t ? (t.album ?: @"") : @"";
}
- (NSString *)currentLyricText {
    if (!_lyrics) return @"";
    MSLyricLine *line = [_lyrics currentLineAt:_position];
    return line ? line.text : @"";
}
- (double)currentPositionSec { return _position; }
- (double)currentDurationSec { return _duration; }

// ---------------------------------------------------------------- playlist

- (void)setPlaylist:(NSArray<MSTrack *> *)tracks autoplay:(BOOL)autoplay {
    [_playlist setArray:tracks ?: @[]];
    [_recentHistory removeAllObjects];
    if ([_playlist count] == 0) {
        [self stopPlaybackInternal];
        _currentIndex = -1;
        _lyrics = [[MSLyrics alloc] init];
        _artwork = nil;
        _currentMetadata = nil;
        _position = 0;
        _duration = 0;
        [_settings savePlaylist:_playlist];
        [self notifyTrack]; [self notifyState]; [self notifyLyrics];
        return;
    }
    [_settings savePlaylist:_playlist];
    if (autoplay) [self playIndex:0 manual:NO];
    else {
        _currentIndex = 0;
        [self notifyTrack];
    }
}

- (void)loadOnlineLibrary:(NSArray<MSOnlineTrack *> *)allTracks startAt:(NSInteger)startAt {
    NSMutableArray *tracks = [NSMutableArray array];
    for (MSOnlineTrack *ot in allTracks) [tracks addObject:[MSTrack fromOnline:ot serverUrl:[_online server]]];
    if ([tracks count] == 0) return;
    [_playlist setArray:tracks];
    [_recentHistory removeAllObjects];
    [_settings savePlaylist:_playlist];
    NSInteger idx = (startAt >= 0 && startAt < (NSInteger)[_playlist count]) ? startAt : 0;
    [self playIndex:idx manual:NO];
}

- (void)addTracks:(NSArray<MSTrack *> *)tracks autoplayIfEmpty:(BOOL)autoplayIfEmpty {
    if ([tracks count] == 0) return;
    NSMutableSet *existing = [NSMutableSet set];
    for (MSTrack *t in _playlist) [existing addObject:[t identity]];
    NSInteger added = 0;
    for (MSTrack *t in tracks) {
        NSString *ident = [t identity];
        if ([existing containsObject:ident]) continue;
        [existing addObject:ident];
        [_playlist addObject:t];
        added++;
    }
    if (added == 0) return;
    [_settings savePlaylist:_playlist];
    if (_currentIndex < 0) {
        if (autoplayIfEmpty) [self playIndex:0 manual:NO];
        else [self notifyTrack];
    } else {
        [self notifyTrack];
    }
}

- (void)removeAllTracks {
    [self stopPlaybackInternal];
    _activeStreamTrack = nil;
    [_playlist removeAllObjects];
    _currentIndex = -1;
    [_recentHistory removeAllObjects];
    _lyrics = [[MSLyrics alloc] init];
    _artwork = nil;
    _currentMetadata = nil;
    [_settings savePlaylist:_playlist];
    [self notifyTrack]; [self notifyState]; [self notifyLyrics];
}

- (void)restorePlaylist:(NSArray<MSTrack *> *)tracks {
    [_playlist setArray:tracks ?: @[]];
    [_recentHistory removeAllObjects];
    _activeStreamTrack = nil;
    _currentIndex = [_playlist count] > 0 ? 0 : -1;
    if ([_playlist count] > 0) _duration = [_playlist[0] durationSec];
    [self notifyTrack]; [self notifyState];
}

- (void)loadPlaylistFromDisk {
    [self restorePlaylist:[_settings loadPlaylist]];
}

// ---------------------------------------------------------------- playback

- (void)playIndex:(NSInteger)index manual:(BOOL)manual {
    if (index < 0 || index >= (NSInteger)[_playlist count]) return;
    _activeStreamTrack = nil;
    _currentIndex = index;
    MSAddRecentHistory(_recentHistory, index);
    _loadGen++;
    NSInteger gen = _loadGen;
    _lyrics = [[MSLyrics alloc] init];
    _artwork = nil;
    _currentMetadata = nil;
    _position = 0;
    _duration = [_playlist[(NSUInteger)index] durationSec];
    _isLoadingTrack = YES;
    [self notifyTrack]; [self notifyLyrics]; [self notifyProgress]; [self notifyState];

    MSTrack *track = _playlist[(NSUInteger)index];
    if ([track isOnlineTrack]) {
        MSOnlineTrack *obj = [[MSOnlineTrack alloc] init];
        obj.trackId = track.onlineTrackId ?: @"";
        obj.title = track.title ?: @"";
        obj.artist = track.artist ?: @"";
        obj.album = track.album ?: @"";
        obj.downloadUrl = track.onlineUrl ?: @"";
        obj.ext = track.onlineExt ?: @"";
        obj.hasLyrics = YES;
        obj.hasArtwork = track.hasArtwork;
        __weak MSPlayerEngine *weakSelf = self;
        dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_HIGH, 0), ^{
            MSPlayerEngine *strongSelf = weakSelf;
            if (!strongSelf) return;
            NSError *err = nil;
            NSString *file = [strongSelf.online downloadTrack:obj reuseCache:NO error:&err];
            dispatch_async(dispatch_get_main_queue(), ^{
                MSPlayerEngine *s = weakSelf;
                if (!s) return;
                if (!file) {
                    if (gen == s->_loadGen) {
                        s.isLoadingTrack = NO;
                        [s notifyError:[@"在线曲目获取失败：" stringByAppendingString:err.localizedDescription ?: @"未知错误"]];
                        [s notifyState];
                    }
                    return;
                }
                if (gen != s->_loadGen) {
                    [[NSFileManager defaultManager] removeItemAtPath:file error:NULL];
                    return;
                }
                if (s->_lastOnlineTemp && ![s->_lastOnlineTemp isEqualToString:file]) {
                    [[NSFileManager defaultManager] removeItemAtPath:s->_lastOnlineTemp error:NULL];
                }
                s->_lastOnlineTemp = file;
                NSInteger idx = index;
                if (idx >= 0 && idx < (NSInteger)[s.playlist count] &&
                    [s.playlist[(NSUInteger)idx].onlineTrackId isEqualToString:track.onlineTrackId]) {
                    s.playlist[(NSUInteger)idx].path = [file lastPathComponent];
                }
                [s prepareTrackPath:file index:idx gen:gen];
            });
        });
    } else {
        NSString *path = MSLocalPathFromTrackPath(track.path);
        if (!MSFileExists(path)) {
            _isLoadingTrack = NO;
            [self notifyError:[@"文件不存在：" stringByAppendingString:[path lastPathComponent]]];
            [self notifyState];
            return;
        }
        [self prepareTrackPath:path index:index gen:gen];
    }
}

- (void)prepareTrackPath:(NSString *)path index:(NSInteger)index gen:(NSInteger)gen {
    _activeStreamTrack = nil;
    _currentFilePath = path;
    MSTrack *snapshot = (index >= 0 && index < (NSInteger)[_playlist count]) ? _playlist[(NSUInteger)index] : [[MSTrack alloc] init];
    __weak MSPlayerEngine *weakSelf = self;
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_HIGH, 0), ^{
        MSPlayerEngine *s = weakSelf;
        if (!s) return;
        MSTrackMetadata *meta = [MSTagReader read:path];
        MSLyrics *ls = [[MSLyrics alloc] init];
        [ls loadForTrack:path titleTag:meta.title embeddedText:meta.embeddedLyrics
                  finder:^NSString *(NSString *audioPath, NSString *name) {
                      MSPlayerEngine *ss = weakSelf;
                      return ss ? [ss findSidecarTextForAudio:audioPath name:name] : nil;
                  }];
        NSData *artData = meta.artworkData;
        dispatch_async(dispatch_get_main_queue(), ^{
            MSPlayerEngine *s2 = weakSelf;
            if (!s2 || gen != s2->_loadGen) return;
            s2.currentMetadata = meta;
            [s2.lyrics copyFrom:ls];
            s2.artwork = artData ? [UIImage imageWithData:artData] : nil;
            if (meta.durationSec > 0) s2.duration = meta.durationSec;
            if (index >= 0 && index < (NSInteger)[s2.playlist count]) {
                MSTrack *t = s2.playlist[(NSUInteger)index];
                if ([meta.title length] > 0) t.title = meta.title;
                if ([meta.artist length] > 0) t.artist = meta.artist;
                if ([meta.album length] > 0) t.album = meta.album;
                if ([meta.year length] > 0) t.year = meta.year;
                if ([meta.genre length] > 0) t.genre = meta.genre;
                if ([meta.codec length] > 0) t.codec = meta.codec;
                if (meta.durationSec > 0) t.durationSec = meta.durationSec;
                if (s2.artwork != nil) t.hasArtwork = YES;
                s2.playlist[(NSUInteger)index] = t;
                [s2.settings savePlaylist:s2.playlist];
            }
            [s2 notifyTrack]; [s2 notifyLyrics];
            if ([snapshot isOnlineTrack]) {
                NSString *onlineId = snapshot.onlineTrackId;
                BOOL needArt = snapshot.hasArtwork;
                dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_LOW, 0), ^{
                    MSPlayerEngine *s3 = weakSelf;
                    if (!s3) return;
                    NSString *lrc = [s3.online lyricContentTrackId:onlineId versionId:@""];
                    NSData *onlineArtData = nil;
                    if (needArt) {
                        MSOnlineTrack *ot = [[MSOnlineTrack alloc] init];
                        ot.trackId = onlineId ?: @"";
                        ot.title = snapshot.title ?: @"";
                        ot.hasArtwork = YES;
                        NSString *artPath = [s3.online downloadArtwork:ot];
                        if (artPath) onlineArtData = [NSData dataWithContentsOfFile:artPath];
                    }
                    dispatch_async(dispatch_get_main_queue(), ^{
                        MSPlayerEngine *s4 = weakSelf;
                        if (!s4 || gen != s4->_loadGen) return;
                        if ([MSTrim(lrc) length] > 0) {
                            [s4.lyrics loadTextForOnline:lrc];
                            [s4 notifyLyrics];
                        }
                        if (s4.artwork == nil && onlineArtData) {
                            s4.artwork = [UIImage imageWithData:onlineArtData];
                            [s4 notifyTrack];
                        }
                    });
                });
            }
            [s2 startAudioPlaybackURL:[NSURL fileURLWithPath:path] localPath:path gen:gen allowCleanRetry:YES];
        });
    });
}

- (void)startAudioPlaybackURL:(NSURL *)url localPath:(NSString *)localPath gen:(NSInteger)gen allowCleanRetry:(BOOL)allowCleanRetry {
    [self stopPlayersOnly];
    _fallbackPath = localPath;
    _allowFallbackNow = allowCleanRetry;
    AVPlayerItem *item = [AVPlayerItem playerItemWithURL:url];
    AVPlayer *player = [AVPlayer playerWithPlayerItem:item];
    player.volume = (float)[_settings volumePercent] / 100.0f;
    _avPlayer = player;
    _avItem = item;
    [item addObserver:self forKeyPath:@"status" options:NSKeyValueObservingOptionNew context:NULL];
    _observingStatus = YES;
    __weak MSPlayerEngine *weakSelf = self;
    _endObserver = [[NSNotificationCenter defaultCenter]
        addObserverForName:AVPlayerItemDidPlayToEndTimeNotification object:item queue:[NSOperationQueue mainQueue]
                usingBlock:^(NSNotification *note) {
                    MSPlayerEngine *s = weakSelf;
                    if (!s || gen != s->_loadGen) return;
                    [s onTrackCompleted];
                }];
    [player play];
    _isPlaying = YES;
    _isLoadingTrack = NO;
    [self startProgressTimer];
    [self notifyState];
    [self updateNowPlaying];
}

- (void)startAudioPlaybackPath:(NSString *)path gen:(NSInteger)gen allowCleanRetry:(BOOL)allowCleanRetry {
    [self startAudioPlaybackURL:[NSURL fileURLWithPath:path] localPath:path gen:gen allowCleanRetry:allowCleanRetry];
}

- (void)observeValueForKeyPath:(NSString *)keyPath ofObject:(id)object change:(NSDictionary *)change context:(void *)context {
    if (object == _avItem && [keyPath isEqualToString:@"status"]) {
        AVPlayerItem *item = (AVPlayerItem *)object;
        if (item.status == AVPlayerItemStatusFailed) {
            NSError *err = item.error;
            NSInteger gen = _loadGen;
            dispatch_async(dispatch_get_main_queue(), ^{
                if (gen == self->_loadGen) [self handlePlaybackFailure:err gen:gen];
            });
        }
    }
}

- (void)handlePlaybackFailure:(NSError *)error gen:(NSInteger)gen {
    [self stopPlayersOnly];
    if (!_fallbackPath) {
        _isPlaying = NO;
        _isLoadingTrack = NO;
        if (_activeStreamTrack) {
            _activeStreamTrack = nil;
            [self notifyTrack];
        }
        [self notifyError:[@"无法播放：" stringByAppendingString:error.localizedDescription ?: @"未知错误"]];
        [self notifyState];
        return;
    }
    if (_allowFallbackNow) {
        _allowFallbackNow = NO;
        NSString *clean = [MSCachesDir() stringByAppendingPathComponent:
            [NSString stringWithFormat:@"mks_clean_%@.mp3", [[NSUUID UUID] UUIDString]]];
        if ([MSTagReader makeCleanMp3From:_fallbackPath to:clean]) {
            [self startAudioPlaybackPath:clean gen:gen allowCleanRetry:NO];
            return;
        }
    }
    NSError *apErr = nil;
    AVAudioPlayer *ap = [[AVAudioPlayer alloc] initWithContentsOfURL:[NSURL fileURLWithPath:_fallbackPath] error:&apErr];
    if (ap) {
        [self stopPlayersOnly];
        _audioPlayer = ap;
        ap.delegate = self;
        ap.volume = (float)[_settings volumePercent] / 100.0f;
        [ap prepareToPlay];
        if ([ap play]) {
            _isPlaying = YES;
            _isLoadingTrack = NO;
            [self startProgressTimer];
            [self notifyState];
            [self updateNowPlaying];
            return;
        }
    }
    _isPlaying = NO;
    _isLoadingTrack = NO;
    if (_activeStreamTrack) {
        _activeStreamTrack = nil;
        [self notifyTrack];
    }
    NSString *reason = error ? error.localizedDescription : (apErr ? apErr.localizedDescription : @"解码失败");
    if (!reason) reason = @"未知错误";
    [self notifyError:[@"无法播放：" stringByAppendingString:reason]];
    [self notifyState];
}

- (void)togglePlayPause {
    if (![self currentTrack]) {
        if ([_playlist count] > 0) [self playIndex:0 manual:NO];
        else if (_onEmptyPlaylistPlay) _onEmptyPlaylistPlay();
        return;
    }
    if (_isPlaying) [self pause]; else [self resume];
}

- (void)pause {
    [_avPlayer pause];
    [_audioPlayer pause];
    _isPlaying = NO;
    [self notifyState];
    [self updateNowPlaying];
}

- (void)resume {
    if (_avPlayer) {
        [_avPlayer play];
    } else if (_audioPlayer) {
        [_audioPlayer play];
    } else {
        if (_activeStreamTrack) return;
        if (_currentIndex >= 0 && _currentIndex < (NSInteger)[_playlist count]) {
            [self playIndex:_currentIndex manual:NO];
        }
        return;
    }
    _isPlaying = YES;
    [self notifyState];
    [self updateNowPlaying];
}

- (void)stopPlaybackInternal {
    _loadGen++;
    _activeStreamTrack = nil;
    [self stopPlayersOnly];
    _isPlaying = NO;
    _isLoadingTrack = NO;
    [_progressTimer invalidate];
    _progressTimer = nil;
    [self updateNowPlaying];
    [self notifyState];
}

- (void)stopPlayersOnly {
    [_progressTimer invalidate];
    _progressTimer = nil;
    if (_observingStatus && _avItem) {
        @try { [_avItem removeObserver:self forKeyPath:@"status"]; } @catch (NSException *e) {}
    }
    _observingStatus = NO;
    if (_endObserver) {
        [[NSNotificationCenter defaultCenter] removeObserver:_endObserver];
        _endObserver = nil;
    }
    if (_audioPlayer) {
        [_audioPlayer stop];
        _audioPlayer.delegate = nil;
        _audioPlayer = nil;
    }
    [_avPlayer pause];
    _avPlayer = nil;
    _avItem = nil;
}

- (void)playStreamTrack:(MSOnlineTrack *)ot {
    if ([ot.streamUrl length] == 0) {
        [self notifyError:@"该曲目没有流式播放地址"];
        return;
    }
    NSString *base = [_online server] ?: @"";
    while ([base hasSuffix:@"/"] && [base length] > 0) base = [base substringToIndex:[base length] - 1];
    NSString *urlStr = ot.streamUrl;
    if (![urlStr hasPrefix:@"http://"] && ![urlStr hasPrefix:@"https://"]) {
        urlStr = [base stringByAppendingString:([urlStr hasPrefix:@"/"] ? urlStr : [@"/" stringByAppendingString:urlStr])];
    }
    NSURL *url = [NSURL URLWithString:urlStr];
    if (!url) { [self notifyError:@"流式地址无效"]; return; }
    _activeStreamTrack = [MSTrack fromOnline:ot serverUrl:[_online server]];
    _loadGen++;
    NSInteger gen = _loadGen;
    _lyrics = [[MSLyrics alloc] init];
    _artwork = nil;
    _currentMetadata = nil;
    _position = 0;
    _duration = 0;
    _isLoadingTrack = YES;
    [self notifyTrack]; [self notifyLyrics]; [self notifyProgress]; [self notifyState];

    NSString *onlineId = ot.trackId;
    BOOL needArt = ot.hasArtwork;
    __weak MSPlayerEngine *weakSelf = self;
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_LOW, 0), ^{
        MSPlayerEngine *s = weakSelf;
        if (!s) return;
        NSString *lrc = [s.online lyricContentTrackId:onlineId versionId:@""];
        NSData *artData = nil;
        if (needArt) {
            NSString *artPath = [s.online downloadArtwork:ot];
            if (artPath) artData = [NSData dataWithContentsOfFile:artPath];
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            MSPlayerEngine *s2 = weakSelf;
            if (!s2 || gen != s2->_loadGen) return;
            if ([MSTrim(lrc) length] > 0) {
                [s2.lyrics loadTextForOnline:lrc];
                [s2 notifyLyrics];
            }
            if (s2.artwork == nil && artData) {
                s2.artwork = [UIImage imageWithData:artData];
                [s2 notifyTrack];
            }
        });
    });
    [self startAudioPlaybackURL:url localPath:nil gen:gen allowCleanRetry:NO];
}

- (void)playNextManual {
    if ([_playlist count] == 0) { _activeStreamTrack = nil; [self stopPlaybackInternal]; return; }
    if (_currentIndex < 0) { [self playIndex:0 manual:NO]; return; }
    NSInteger next = MSManualNextIndex(_currentIndex, (NSInteger)[_playlist count]);
    if (next >= 0) [self playIndex:next manual:YES];
}

- (void)playNextAuto {
    if ([_playlist count] == 0) { _activeStreamTrack = nil; [self stopPlaybackInternal]; return; }
    NSInteger count = (NSInteger)[_playlist count];
    NSInteger next = MSPickNextIndex(_playMode, _currentIndex, count, _recentHistory,
                                     MSRuntimeSeed(_currentIndex, NO), NO);
    if (next >= 0) [self playIndex:next manual:NO];
}

- (void)playPrev {
    if ([_playlist count] == 0) { _activeStreamTrack = nil; [self stopPlaybackInternal]; return; }
    if (_currentIndex < 0) { [self playIndex:0 manual:NO]; return; }
    NSInteger prev = MSManualPrevIndex(_currentIndex, (NSInteger)[_playlist count]);
    if (prev >= 0) [self playIndex:prev manual:YES];
}

- (void)seekTo:(double)seconds {
    double upper = _duration > 0 ? _duration : seconds;
    double target = MAX(0.0, MIN(seconds, upper));
    _position = target;
    if (_avPlayer) {
        [_avPlayer seekToTime:CMTimeMakeWithSeconds(target, 600)
              toleranceBefore:kCMTimeZero toleranceAfter:kCMTimeZero];
    } else if (_audioPlayer) {
        _audioPlayer.currentTime = target;
    }
    [self notifyProgress];
}

- (void)setVolumePercent:(NSInteger)percent {
    NSInteger p = MIN(100, MAX(0, percent));
    _settings.volumePercent = p;
    float v = (float)p / 100.0f;
    _avPlayer.volume = v;
    _audioPlayer.volume = v;
}

- (void)startProgressTimer {
    [_progressTimer invalidate];
    _progressTimer = [NSTimer timerWithTimeInterval:0.2 target:self selector:@selector(tick) userInfo:nil repeats:YES];
    [[NSRunLoop mainRunLoop] addTimer:_progressTimer forMode:NSRunLoopCommonModes];
}

- (void)tick {
    double pos = 0.0, dur = _duration;
    if (_avPlayer) {
        AVPlayerItem *item = _avPlayer.currentItem;
        if (!item) return;
        double t = CMTimeGetSeconds(item.currentTime);
        if (!isnan(t) && isfinite(t)) pos = t;
        double d = CMTimeGetSeconds(item.duration);
        if (!isnan(d) && isfinite(d) && d > 0) dur = d;
    } else if (_audioPlayer) {
        pos = _audioPlayer.currentTime;
        if (_audioPlayer.duration > 0) dur = _audioPlayer.duration;
    } else {
        return;
    }
    if (dur > 0) _duration = dur;
    if (pos < 0) pos = 0;
    if (dur > 0 && pos > dur) pos = dur;
    _position = pos;
    [self notifyProgress];
}

- (void)onTrackCompleted {
    _isPlaying = NO;
    if (_activeStreamTrack) {
        _activeStreamTrack = nil;
        [self stopPlayersOnly];
        [self notifyTrack];
        [self notifyState];
        return;
    }
    NSInteger count = (NSInteger)[_playlist count];
    if (count <= 0) return;
    NSInteger next = MSPickNextIndex(_playMode, _currentIndex, count, _recentHistory,
                                     MSRuntimeSeed(_currentIndex, NO), NO);
    if (next >= 0) [self playIndex:next manual:NO];
    else [self notifyState];
}

- (void)audioPlayerDidFinishPlaying:(AVAudioPlayer *)player successfully:(BOOL)flag {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (self->_audioPlayer != player) return;
        if (flag) [self onTrackCompleted];
    });
}
- (void)audioPlayerDecodeErrorDidOccur:(AVAudioPlayer *)player error:(NSError *)error {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (self->_audioPlayer != player) return;
        self->_isPlaying = NO;
        [self notifyError:[@"无法播放：" stringByAppendingString:error.localizedDescription ?: @"解码失败"]];
        [self notifyState];
    });
}

// ---------------------------------------------------------------- modes & sort

- (void)cyclePlayMode {
    [self setPlayMode:(_playMode + 1) % 4];
    _statusText = [@"播放模式：" stringByAppendingString:MSPlayModeName(_playMode)];
    [self notifyState];
}
- (void)setPlayMode:(NSInteger)mode {
    _playMode = MIN(3, MAX(0, mode));
    _settings.playMode = _playMode;
    [self notifyState];
}
- (void)cycleSortMode {
    [self setSortMode:(_sortMode + 1) % 3];
}
- (void)setSortMode:(NSInteger)mode {
    _sortMode = MIN(2, MAX(0, mode));
    _settings.sortMode = _sortMode;
    if ([_playlist count] > 0 && (_sortMode == MS_SORT_RANDOM || _sortMode == MS_SORT_LEXICO)) {
        MSTrack *playing = [self currentTrack];
        NSString *playingId = playing ? [playing identity] : nil;
        MSApplySort(_playlist, _sortMode, MSRuntimeSeed(_currentIndex, YES));
        [_recentHistory removeAllObjects];
        if (playingId) {
            for (NSUInteger i = 0; i < [_playlist count]; i++) {
                if ([[_playlist[i] identity] isEqualToString:playingId]) {
                    _currentIndex = (NSInteger)i;
                    break;
                }
            }
        }
        [_settings savePlaylist:_playlist];
        [self notifyTrack];
    }
    _statusText = [@"排序：" stringByAppendingString:MSSortModeName(_sortMode)];
    [self notifyState];
}

// ---------------------------------------------------------------- lyrics

- (NSString *)readTextIfExists:(NSString *)path {
    NSData *data = [NSData dataWithContentsOfFile:path];
    if (!data) return nil;
    return MSDecodeText(data);
}

- (NSString *)findSidecarTextForAudio:(NSString *)audioPath name:(NSString *)name {
    if ([name length] == 0) return nil;
    NSString *target = [[name stringByAppendingString:@".lrc"] lowercaseString];
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *dir = [audioPath stringByDeletingLastPathComponent];
    if ([dir length] > 0) {
        NSArray *items = [fm contentsOfDirectoryAtPath:dir error:NULL];
        for (NSString *item in items) {
            if ([[item lowercaseString] isEqualToString:target]) {
                NSString *txt = [self readTextIfExists:[dir stringByAppendingPathComponent:item]];
                if (txt) return txt;
            }
        }
    }
    NSString *appDir = MSLyricsDir();
    NSString *direct = [appDir stringByAppendingPathComponent:[name stringByAppendingString:@".lrc"]];
    NSString *txt = [self readTextIfExists:direct];
    if (txt) return txt;
    NSArray *lyrItems = [fm contentsOfDirectoryAtPath:appDir error:NULL];
    for (NSString *item in lyrItems) {
        if ([[item lowercaseString] isEqualToString:target]) {
            txt = [self readTextIfExists:[appDir stringByAppendingPathComponent:item]];
            if (txt) return txt;
        }
    }
    return nil;
}

- (void)reloadLyricsForCurrent {
    MSTrack *t = [self currentTrack];
    if (!t) return;
    if ([t isOnlineTrack]) {
        NSString *tid = t.onlineTrackId;
        __weak MSPlayerEngine *weakSelf = self;
        dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_LOW, 0), ^{
            MSPlayerEngine *s = weakSelf;
            if (!s) return;
            NSString *lrc = [s.online lyricContentTrackId:tid versionId:@""];
            dispatch_async(dispatch_get_main_queue(), ^{
                MSPlayerEngine *s2 = weakSelf;
                if (!s2) return;
                [s2.lyrics clear];
                if ([MSTrim(lrc) length] > 0) [s2.lyrics loadTextForOnline:lrc];
                [s2 notifyLyrics];
            });
        });
        return;
    }
    NSString *path = MSLocalPathFromTrackPath(t.path);
    if ([path length] == 0 && _currentFilePath) path = _currentFilePath;
    if (!MSFileExists(path)) return;
    MSTrackMetadata *meta = _currentMetadata ?: [MSTagReader read:path];
    MSLyrics *ls = [[MSLyrics alloc] init];
    __weak MSPlayerEngine *weakSelf = self;
    [ls loadForTrack:path titleTag:meta.title embeddedText:meta.embeddedLyrics
              finder:^NSString *(NSString *audioPath, NSString *name) {
                  MSPlayerEngine *s = weakSelf;
                  return s ? [s findSidecarTextForAudio:audioPath name:name] : nil;
              }];
    [_lyrics clear];
    if ([ls hasAny]) [_lyrics copyFrom:ls];
    [self notifyLyrics];
}

- (NSString *)saveLrc:(NSString *)content {
    NSData *data = [content dataUsingEncoding:NSUTF8StringEncoding];
    if (!data) return nil;
    NSString *written = nil;
    MSTrack *t = [self currentTrack];
    if (t && ![t isOnlineTrack] && [t.path length] > 0) {
        NSString *audioPath = MSLocalPathFromTrackPath(t.path);
        if ([audioPath length] == 0 && _currentFilePath) audioPath = _currentFilePath;
        NSString *dir = [audioPath stringByDeletingLastPathComponent];
        NSString *sibling = [dir stringByAppendingPathComponent:
                             [MSStemOf([audioPath lastPathComponent]) stringByAppendingString:@".lrc"]];
        if (MSWriteDataToFile(data, sibling)) written = sibling;
    }
    NSString *baseName = @"lyrics";
    if (t) {
        baseName = MSStemOf([t isOnlineTrack] ? [t displayTitle] : MSFileNameOf(t.path));
        if ([baseName length] == 0) baseName = @"lyrics";
    }
    NSString *appFile = [MSLyricsDir() stringByAppendingPathComponent:[baseName stringByAppendingString:@".lrc"]];
    if (MSWriteDataToFile(data, appFile) && !written) written = appFile;
    return written;
}

- (void)applyLyricsText:(NSString *)text sourceName:(NSString *)sourceName {
    [_lyrics clear];
    if ([_lyrics loadTextForOnline:text]) [_lyrics setSource:sourceName];
    [self notifyLyrics];
}

// ---------------------------------------------------------------- online account

- (void)updateServerUrl:(NSString *)url {
    NSString *trimmed = MSTrim(url);
    _settings.serverUrl = trimmed;
    [_online setServer:trimmed];
    _settings.serverToken = @"";
    _settings.serverUser = @"";
}
- (void)ensureServer:(NSString *)url {
    NSString *trimmed = MSTrim(url);
    if (![trimmed isEqualToString:_settings.serverUrl]) [self updateServerUrl:trimmed];
}
- (void)performLogin:(NSString *)user password:(NSString *)password
          completion:(void (^)(NSString *, BOOL))completion {
    NSString *u = MSTrim(user);
    __weak MSPlayerEngine *weakSelf = self;
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_HIGH, 0), ^{
        MSPlayerEngine *s = weakSelf;
        if (!s) return;
        NSError *err = nil;
        MSOAuth *auth = [s.online login:u password:password error:&err];
        MSRunOnMain(^{
            if (completion) {
                if (auth) {
                    s.settings.serverToken = auth.token;
                    s.settings.serverUser = auth.username;
                    completion([NSString stringWithFormat:@"已登录：%@", auth.username], YES);
                } else {
                    completion(err.localizedDescription ?: @"登录失败", NO);
                }
            }
        });
    });
}
- (void)performRegister:(NSString *)user password:(NSString *)password
             completion:(void (^)(NSString *, BOOL))completion {
    NSString *u = MSTrim(user);
    __weak MSPlayerEngine *weakSelf = self;
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_HIGH, 0), ^{
        MSPlayerEngine *s = weakSelf;
        if (!s) return;
        NSError *err = nil;
        MSOAuth *auth = [s.online registerUser:u password:password error:&err];
        MSRunOnMain(^{
            if (completion) {
                if (auth) {
                    s.settings.serverToken = auth.token;
                    s.settings.serverUser = auth.username;
                    completion([NSString stringWithFormat:@"注册并登录成功：%@", auth.username], YES);
                } else {
                    completion(err.localizedDescription ?: @"注册失败", NO);
                }
            }
        });
    });
}
- (void)testConnection:(void (^)(NSString *, BOOL))completion {
    __weak MSPlayerEngine *weakSelf = self;
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_HIGH, 0), ^{
        MSPlayerEngine *s = weakSelf;
        if (!s) return;
        NSError *err = nil;
        BOOL ok = [s.online testConnection:&err];
        MSRunOnMain(^{
            if (completion) completion(ok ? @"连接成功" : (err.localizedDescription ?: @"连接失败"), ok);
        });
    });
}
- (void)logout {
    _settings.serverToken = @"";
    _settings.serverUser = @"";
    [_online clearToken];
}
- (void)setStatus:(NSString *)text {
    _statusText = [text copy] ?: @"";
    [self notifyState];
}
- (void)clearStatus { _statusText = @""; }
@end
