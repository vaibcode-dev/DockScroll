#import <UIKit/UIKit.h>

@interface DSPickerController : UITableViewController

@property (nonatomic, copy) NSArray<NSString *> *selectedBundleIDs;
@property (nonatomic, copy) void (^selectionChanged)(NSArray<NSString *> *bundleIDs);

@end
