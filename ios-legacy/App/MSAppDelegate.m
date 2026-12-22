#import "MSAppDelegate.h"
#import "MSMainViewController.h"
#import "MSPlayerEngine.h"
#import "MSSettings.h"
#import "MSUtilities.h"
#import "MSFloatingBall.h"

@implementation MSAppDelegate {
    MSMainViewController *_main;
}

- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)launchOptions {
    self.window = [[UIWindow alloc] initWithFrame:[[UIScreen mainScreen] bounds]];
    self.window.backgroundColor = [UIColor whiteColor];
    _main = [[MSMainViewController alloc] init];
    self.window.rootViewController = _main;
    [self.window makeKeyAndVisible];

    // 初始化播放引擎：配置 AVAudioSession（后台播放）与锁屏/控制中心远程控制
    (void)[MSPlayerEngine shared];

    // 冷启动时通过“用 MAKASOUNDER 打开”传入的文件（iOS 7/8 使用 UIApplicationLaunchOptionsURLKey）
    id launchURL = [launchOptions objectForKey:UIApplicationLaunchOptionsURLKey];
    if ([launchURL isKindOfClass:[NSURL class]]) {
        [self importIncomingURL:(NSURL *)launchURL];
    }
    return YES;
}

- (BOOL)application:(UIApplication *)application openURL:(NSURL *)url
            options:(NSDictionary *)options {
    return [self importIncomingURL:url];
}

// iOS 7/8 文件关联入口（iOS 9 起优先走上面的 openURL:options:）
- (BOOL)application:(UIApplication *)application openURL:(NSURL *)url
            sourceApplication:(NSString *)sourceApplication annotation:(id)annotation {
    return [self importIncomingURL:url];
}

- (BOOL)importIncomingURL:(NSURL *)url {
    if (!url) return NO;
    NSString *name = [url lastPathComponent];
    NSFileManager *fm = [NSFileManager defaultManager];
    BOOL isDir = NO;
    if ([fm fileExistsAtPath:[url path] isDirectory:&isDir] && isDir) {
        [_main importFolderAtURL:url];
        return YES;
    }
    if ([[MSExtOf(name) lowercaseString] isEqualToString:@"zip"]) {
        [_main importArchiveAtURL:url];
        return YES;
    }
    if (!MSIsSupportedAudioName(name)) return NO;
    BOOL accessed = NO;
    if ([url respondsToSelector:@selector(startAccessingSecurityScopedResource)]) {
        accessed = [url startAccessingSecurityScopedResource];
    }
    [_main importFileURL:url];
    if (accessed) [url stopAccessingSecurityScopedResource];
    return YES;
}

- (void)applicationDidEnterBackground:(UIApplication *)application {
    [[MSSettings shared] savePlaylist:[MSPlayerEngine shared].playlist];
}

- (void)applicationWillTerminate:(UIApplication *)application {
    [[MSSettings shared] savePlaylist:[MSPlayerEngine shared].playlist];
    [[MSFloatingBallController shared] hide];
}

@end
