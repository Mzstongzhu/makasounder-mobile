#import <UIKit/UIKit.h>

@interface MSMainViewController : UIViewController
- (void)importFileURL:(NSURL *)url;
- (void)importFolderAtURL:(NSURL *)url;
- (void)importArchiveAtURL:(NSURL *)url;
- (void)refreshAllUI;
@end
