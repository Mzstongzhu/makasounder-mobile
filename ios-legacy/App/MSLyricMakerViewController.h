#import <UIKit/UIKit.h>

/// 两遍式歌词制作器（参照实现 ui_main.cpp / Android LyricMakerActivity）：
/// 第一遍录入歌词行；第二遍播放时逐行打轴（记录当前播放位置），可撤销、删除、点击已打轴行试听，保存为 .lrc。
@interface MSLyricMakerViewController : UIViewController
@end
