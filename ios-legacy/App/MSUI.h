#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

UIViewController *MSTopViewController(void);
void MSShowAlert(NSString *title, NSString *message);
void MSShowChoice(NSString *title, NSArray<NSString *> *items, void (^handler)(NSInteger index));
