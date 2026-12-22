#import <Foundation/Foundation.h>

/// 安全解压 ZIP 内的音频与 LRC（仅支持 store/deflate，拒绝路径穿越与 ZIP64）。
BOOL MSOpenAudioArchive(NSString *archivePath, NSString *destinationDir, NSError **error);
