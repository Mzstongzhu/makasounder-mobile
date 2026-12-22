#import <UIKit/UIKit.h>

/// 应用委托：创建主窗口、承载主控制器、处理文件关联（其他应用“用 MAKASOUNDER 打开”）。
@interface MSAppDelegate : UIResponder <UIApplicationDelegate>
@property (nonatomic, strong) UIWindow *window;
@end
