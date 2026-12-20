#import <UIKit/UIKit.h>

@interface MobileReplayListController : UITableViewController
- (instancetype)initWithDirectory:(NSURL*)directory selection:(void (^)(NSURL*))selection;
@end
