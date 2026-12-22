#import "MSUI.h"

static UIAlertView *gCurrentAlert = nil;
static id gActionProxy = nil;

@interface MSActionSheetProxy : NSObject <UIActionSheetDelegate>
@property (nonatomic, copy) void (^handler)(NSInteger index);
@end
@implementation MSActionSheetProxy
- (void)actionSheet:(UIActionSheet *)actionSheet clickedButtonAtIndex:(NSInteger)buttonIndex {
    void (^h)(NSInteger) = self.handler;
    gActionProxy = nil;
    if (h) h(buttonIndex);
}
- (void)actionSheetCancel:(UIActionSheet *)actionSheet {
    gActionProxy = nil;
}
@end

UIViewController *MSTopViewController(void) {
    UIWindow *win = [[UIApplication sharedApplication] keyWindow];
    if (!win) {
        NSArray *wins = [[UIApplication sharedApplication] windows];
        if ([wins count] > 0) win = wins[0];
    }
    UIViewController *vc = win.rootViewController;
    while (vc.presentedViewController) vc = vc.presentedViewController;
    if ([vc isKindOfClass:[UINavigationController class]]) vc = [(UINavigationController *)vc visibleViewController];
    if ([vc isKindOfClass:[UITabBarController class]]) vc = [(UITabBarController *)vc selectedViewController];
    return vc;
}

void MSShowAlert(NSString *title, NSString *message) {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (NSClassFromString(@"UIAlertController")) {
            UIAlertController *ac = [UIAlertController alertControllerWithTitle:title message:message
                                                                 preferredStyle:UIAlertControllerStyleAlert];
            [ac addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleDefault handler:nil]];
            UIViewController *top = MSTopViewController();
            if (top) [top presentViewController:ac animated:YES completion:nil];
            return;
        }
        UIAlertView *av = [[UIAlertView alloc] initWithTitle:title message:message delegate:nil
                                           cancelButtonTitle:@"好" otherButtonTitles:nil];
        gCurrentAlert = av;
        [av show];
    });
}

void MSShowChoice(NSString *title, NSArray<NSString *> *items, void (^handler)(NSInteger index)) {
    dispatch_async(dispatch_get_main_queue(), ^{
        UIViewController *top = MSTopViewController();
        if (NSClassFromString(@"UIAlertController")) {
            UIAlertController *ac = [UIAlertController alertControllerWithTitle:title message:nil
                                                                 preferredStyle:UIAlertControllerStyleActionSheet];
            NSInteger i = 0;
            for (NSString *item in items) {
                NSInteger idx = i++;
                [ac addAction:[UIAlertAction actionWithTitle:item style:UIAlertActionStyleDefault
                                                     handler:^(UIAlertAction *a) { if (handler) handler(idx); }]];
            }
            [ac addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
            // iPad 上 action sheet 必须以 popover 呈现并指定锚点，否则会抛异常
            if (ac.popoverPresentationController && top.view) {
                ac.popoverPresentationController.sourceView = top.view;
                ac.popoverPresentationController.sourceRect = CGRectMake(CGRectGetMidX(top.view.bounds),
                                                                          CGRectGetMidY(top.view.bounds), 1, 1);
                ac.popoverPresentationController.permittedArrowDirections = 0;
            }
            if (top) [top presentViewController:ac animated:YES completion:nil];
            return;
        }
        UIActionSheet *sheet = [[UIActionSheet alloc] initWithTitle:title delegate:nil
                                                  cancelButtonTitle:nil destructiveButtonTitle:nil
                                                  otherButtonTitles:nil];
        for (NSString *item in items) [sheet addButtonWithTitle:item];
        sheet.cancelButtonIndex = [sheet addButtonWithTitle:@"取消"];
        MSActionSheetProxy *proxy = [[MSActionSheetProxy alloc] init];
        proxy.handler = handler;
        sheet.delegate = proxy;
        gActionProxy = proxy;
        [sheet showInView:(top.view ?: [[UIApplication sharedApplication] keyWindow])];
    });
}
