#import <Foundation/Foundation.h>

/// JavaScriptCore 插件管理（iOS 旧设备版；iOS 7+ 系统自带 JavaScriptCore）。
/// 插件目录：Documents/plugins/*.js；安全模型与参考实现一致：第三方代码与主程序同权限，加载前必须警告。
@interface MSPluginManager : NSObject
+ (instancetype)shared;
@property (nonatomic, readonly) NSArray<NSString *> *pluginFiles;
@property (nonatomic, readonly) NSArray<NSString *> *loadedNames;
@property (nonatomic, readonly) NSSet *loadedFiles;
@property (nonatomic, readonly) NSArray<NSDictionary *> *buttons; // title / pluginIndex / buttonIndex
@property (nonatomic, readonly) BOOL isAnyLoaded;
@property (nonatomic, readonly) NSString *statusDescription;
@property (nonatomic, copy) void (^onPluginsChanged)(void);
- (void)refreshFiles;
- (NSString *)loadAll;
- (void)unloadAll;
- (void)invokeButtonAtIndex:(NSInteger)index;
@end
