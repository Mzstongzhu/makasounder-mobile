#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

/// 应用内悬浮歌词球（iOS 禁止跨应用系统级悬浮窗，因此覆盖在主窗口内）。
/// 支持左右边缘自动缩成半透明圆形封面球、展开窗右上角圆形缩小按钮、24ms 缓动贴边。
@interface MSFloatingBallController : NSObject
+ (instancetype)shared;
- (BOOL)isShown;
- (BOOL)isCompact;
- (void)show;
- (void)hide;
- (void)unlock;
- (void)collapse;
@end
