#import "MSPluginManager.h"
#import "MSUtilities.h"
#import "MSPlayerEngine.h"
#import <JavaScriptCore/JavaScriptCore.h>

@protocol MSPluginHostExport <JSExport>
- (void)playPause;
- (void)next;
- (void)prev;
- (void)playIndex:(NSNumber *)index;
- (void)seek:(NSNumber *)seconds;
- (void)status:(NSString *)text;
- (NSNumber *)playlistCount;
- (NSString *)trackTitle;
- (NSString *)trackArtist;
- (NSNumber *)currentIndex;
- (NSNumber *)addButton:(NSString *)title;
@end

@interface MSPluginHost : NSObject <MSPluginHostExport>
@property (nonatomic, strong) NSMutableArray *pendingButtonTitles;
@end

@implementation MSPluginHost
- (void)runOnMain:(dispatch_block_t)block {
    if ([NSThread isMainThread]) block();
    else dispatch_async(dispatch_get_main_queue(), block);
}
- (void)playPause {
    [self runOnMain:^{ [[MSPlayerEngine shared] togglePlayPause]; }];
}
- (void)next {
    [self runOnMain:^{ [[MSPlayerEngine shared] playNextManual]; }];
}
- (void)prev {
    [self runOnMain:^{ [[MSPlayerEngine shared] playPrev]; }];
}
- (void)playIndex:(NSNumber *)index {
    NSInteger i = [index integerValue];
    [self runOnMain:^{ [[MSPlayerEngine shared] playIndex:i manual:YES]; }];
}
- (void)seek:(NSNumber *)seconds {
    double s = [seconds doubleValue];
    [self runOnMain:^{ [[MSPlayerEngine shared] seekTo:s]; }];
}
- (void)status:(NSString *)text {
    NSString *t = [text copy] ?: @"";
    [self runOnMain:^{ [[MSPlayerEngine shared] setStatus:t]; }];
}
- (NSNumber *)playlistCount { return @([[MSPlayerEngine shared].playlist count]); }
- (NSString *)trackTitle { return [[MSPlayerEngine shared] currentTitle]; }
- (NSString *)trackArtist { return [[MSPlayerEngine shared] currentArtist]; }
- (NSNumber *)currentIndex { return @([[MSPlayerEngine shared] currentIndex]); }
- (NSNumber *)addButton:(NSString *)title {
    NSString *t = [title copy] ?: @"按钮";
    if (!_pendingButtonTitles) _pendingButtonTitles = [NSMutableArray array];
    [_pendingButtonTitles addObject:t];
    return @([_pendingButtonTitles count] - 1);
}
@end

@implementation MSPluginManager {
    NSMutableArray<JSContext *> *_contexts;
    NSArray<NSString *> *_pluginFiles;
    NSMutableArray<NSString *> *_loadedNames;
    NSMutableSet *_loadedFiles;
    NSMutableArray<NSDictionary *> *_buttons;
    NSString *_lastError;
}

+ (instancetype)shared {
    static MSPluginManager *obj = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ obj = [[MSPluginManager alloc] init]; });
    return obj;
}
- (instancetype)init {
    self = [super init];
    if (self) {
        _contexts = [NSMutableArray array];
        _pluginFiles = @[];
        _loadedNames = [NSMutableArray array];
        _loadedFiles = [NSMutableSet set];
        _buttons = [NSMutableArray array];
        _lastError = @"";
    }
    return self;
}

- (NSArray<NSString *> *)pluginFiles { return _pluginFiles ?: @[]; }
- (NSArray<NSString *> *)loadedNames { return _loadedNames; }
- (NSSet *)loadedFiles { return _loadedFiles; }
- (NSArray<NSDictionary *> *)buttons { return _buttons; }
- (BOOL)isAnyLoaded { return [_contexts count] > 0; }

- (NSString *)statusDescription {
    if ([_pluginFiles count] == 0) return @"插件目录为空：把 .js 插件放入“文件”App → MAKASOUNDER → plugins 后点击刷新。";
    NSMutableArray *lines = [NSMutableArray array];
    [lines addObject:[NSString stringWithFormat:@"发现 %lu 个插件脚本：", (unsigned long)[_pluginFiles count]]];
    for (NSString *f in _pluginFiles) [lines addObject:[@"  ·  " stringByAppendingString:[f lastPathComponent]]];
    if ([_loadedNames count] > 0) {
        [lines addObject:[@"已加载：" stringByAppendingString:[_loadedNames componentsJoinedByString:@"、"]]];
    }
    if ([_lastError length] > 0) [lines addObject:[@"最近错误：" stringByAppendingString:_lastError]];
    return [lines componentsJoinedByString:@"\n"];
}

- (void)refreshFiles {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSArray *items = [fm contentsOfDirectoryAtPath:MSPluginsDir() error:NULL];
    NSMutableArray *out = [NSMutableArray array];
    for (NSString *name in items) {
        if ([[name lowercaseString] hasSuffix:@".js"]) {
            [out addObject:[MSPluginsDir() stringByAppendingPathComponent:name]];
        }
    }
    [out sortUsingSelector:@selector(compare:)];
    _pluginFiles = out;
}

- (void)unloadAll {
    for (JSContext *ctx in _contexts) {
        @try { [ctx evaluateScript:@"(typeof shutdown === 'function') && shutdown()"]; } @catch (NSException *e) {}
    }
    [_contexts removeAllObjects];
    [_loadedNames removeAllObjects];
    [_loadedFiles removeAllObjects];
    [_buttons removeAllObjects];
    if (_onPluginsChanged) _onPluginsChanged();
}

- (NSString *)loadFile:(NSString *)file pluginIndex:(NSInteger)pluginIndex {
    NSError *readErr = nil;
    NSString *source = [NSString stringWithContentsOfFile:file encoding:NSUTF8StringEncoding error:&readErr];
    if (!source) {
        _lastError = [@"无法读取 " stringByAppendingString:[file lastPathComponent]];
        return [NSString stringWithFormat:@"✗ %@：无法读取", [file lastPathComponent]];
    }
    JSContext *ctx = [[JSContext alloc] init];
    if (!ctx) {
        _lastError = @"无法创建脚本环境";
        return [NSString stringWithFormat:@"✗ %@：无法创建脚本环境", [file lastPathComponent]];
    }
    MSPluginHost *host = [[MSPluginHost alloc] init];
    host.pendingButtonTitles = [NSMutableArray array];
    __weak MSPluginManager *weakSelf = self;
    ctx.exceptionHandler = ^(JSContext *c, JSValue *exception) {
        MSPluginManager *s = weakSelf;
        if (s) s->_lastError = [exception toString] ?: @"未知脚本错误";
    };
    ctx[@"host"] = host;
    [ctx evaluateScript:source withSourceURL:[NSURL fileURLWithPath:file]];
    if (ctx.exception) {
        NSString *msg = [ctx.exception toString] ?: @"脚本错误";
        _lastError = [NSString stringWithFormat:@"%@：%@", [file lastPathComponent], msg];
        return [NSString stringWithFormat:@"✗ %@：%@", [file lastPathComponent], msg];
    }
    [ctx evaluateScript:@"(typeof init === 'function') && init()"];
    if (ctx.exception) {
        NSString *msg = [ctx.exception toString] ?: @"初始化错误";
        _lastError = [NSString stringWithFormat:@"%@：%@", [file lastPathComponent], msg];
        return [NSString stringWithFormat:@"✗ %@：%@", [file lastPathComponent], msg];
    }
    NSString *name = [file lastPathComponent];
    JSValue *pn = ctx[@"pluginName"];
    if (pn && ![pn isUndefined]) {
        NSString *s = [pn toString];
        if ([s length] > 0) name = s;
    }
    [_contexts addObject:ctx];
    [_loadedNames addObject:name];
    [_loadedFiles addObject:[file lastPathComponent]];
    NSInteger bi = 0;
    for (NSString *title in host.pendingButtonTitles) {
        [_buttons addObject:@{@"title": title, @"pluginIndex": @(pluginIndex), @"buttonIndex": @(bi++)}];
    }
    [host.pendingButtonTitles removeAllObjects];
    return [NSString stringWithFormat:@"✓ %@（%@）", name, [file lastPathComponent]];
}

- (NSString *)loadAll {
    [self refreshFiles];
    NSMutableArray *log = [NSMutableArray array];
    for (NSString *file in _pluginFiles) {
        NSInteger pluginIndex = (NSInteger)[_contexts count];
        [log addObject:[self loadFile:file pluginIndex:pluginIndex]];
    }
    if (_onPluginsChanged) _onPluginsChanged();
    return [log componentsJoinedByString:@"\n"];
}

- (void)invokeButtonAtIndex:(NSInteger)index {
    if (index < 0 || index >= (NSInteger)[_buttons count]) return;
    NSDictionary *b = _buttons[(NSUInteger)index];
    NSInteger pi = [b[@"pluginIndex"] integerValue];
    NSInteger bi = [b[@"buttonIndex"] integerValue];
    if (pi < 0 || pi >= (NSInteger)[_contexts count]) return;
    JSContext *ctx = _contexts[(NSUInteger)pi];
    _lastError = @"";
    [ctx evaluateScript:[NSString stringWithFormat:@"(typeof onButton === 'function') && onButton(%ld)", (long)bi]];
    if (ctx.exception || [_lastError length] > 0) {
        NSString *msg = [_lastError length] > 0 ? _lastError : ([ctx.exception toString] ?: @"脚本错误");
        [[MSPlayerEngine shared] setStatus:[@"插件错误：" stringByAppendingString:msg]];
        _lastError = @"";
    }
}
@end
