#import "DSAppDelegate.h"

#import "DSSettingsController.h"

@implementation DSAppDelegate

- (BOOL)application:(UIApplication *)application
        didFinishLaunchingWithOptions:(NSDictionary *)launchOptions {
	self.window = [[UIWindow alloc] initWithFrame:[[UIScreen mainScreen] bounds]];

	DSSettingsController *root = [[DSSettingsController alloc] initWithStyle:UITableViewStyleInsetGrouped];
	UINavigationController *navigation = [[UINavigationController alloc] initWithRootViewController:root];
	navigation.navigationBar.prefersLargeTitles = YES;

	self.window.rootViewController = navigation;
	[self.window makeKeyAndVisible];
	return YES;
}

@end
