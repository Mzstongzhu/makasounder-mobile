#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

/// 通用工具函数，对应/Android/iOS Swift 版的 Utilities。
NSString *MSTrim(NSString *s);
NSArray<NSString *> *MSSplitLines(NSString *text);
NSString *MSCleanTagText(NSString *s);
NSString *MSFormatTime(double seconds);
NSString *MSFileNameOf(NSString *path);
NSString *MSStemOf(NSString *name);
NSString *MSExtOf(NSString *name);
BOOL MSIsSupportedAudioName(NSString *name);
NSString *MSURLEncode(NSString *s);
NSString *MSDecodeText(NSData *data);

NSString *MSDocumentsDir(void);
NSString *MSMusicDir(void);
NSString *MSLyricsDir(void);
NSString *MSPluginsDir(void);
NSString *MSCachesDir(void);
NSString *MSOnlineCacheDir(void);
NSString *MSArtworkCacheDir(void);
void MSEnsureDir(NSString *path);
BOOL MSWriteDataToFile(NSData *data, NSString *path);
BOOL MSFileExists(NSString *path);
NSData *MSReadFile(NSString *path);

NSString *MSStr(id any);
double MSNum(id any);
NSString *MSAddressOf(id obj);
