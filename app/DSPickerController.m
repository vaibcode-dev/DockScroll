#import "DSPickerController.h"

#import <objc/message.h>
#import <objc/runtime.h>

#pragma mark - Приватные API LaunchServices / UIKit

@interface UIImage (DSPickerPrivate)
+ (UIImage *)_applicationIconImageForBundleIdentifier:(NSString *)bundleIdentifier
                                               format:(NSUInteger)format
                                                scale:(CGFloat)scale;
@end

#pragma mark - Загрузка списка приложений

static NSString *DSPickerString(id object, SEL selector) {
	if (!object || ![object respondsToSelector:selector]) {
		return nil;
	}
	id value = ((id (*)(id, SEL))objc_msgSend)(object, selector);
	return [value isKindOfClass:[NSString class]] ? (NSString *)value : nil;
}

static NSArray<NSDictionary *> *DSScanApplicationDirectories(void) {
	NSMutableArray<NSDictionary *> *apps = [NSMutableArray array];
	NSMutableSet<NSString *> *seen = [NSMutableSet set];
	NSFileManager *manager = [NSFileManager defaultManager];

	for (NSString *directory in @[ @"/var/jb/Applications", @"/Applications" ]) {
		NSArray<NSString *> *contents = [manager contentsOfDirectoryAtPath:directory error:NULL];
		for (NSString *name in contents) {
			if (![name hasSuffix:@".app"]) {
				continue;
			}
			NSString *path = [directory stringByAppendingPathComponent:name];
			NSDictionary *info = [NSDictionary dictionaryWithContentsOfFile:
			                                       [path stringByAppendingPathComponent:@"Info.plist"]];
			if (![info isKindOfClass:[NSDictionary class]]) {
				continue;
			}

			NSString *bundleIdentifier = info[@"CFBundleIdentifier"];
			NSString *executable = info[@"CFBundleExecutable"];
			if (![bundleIdentifier isKindOfClass:[NSString class]] ||
			    ![executable isKindOfClass:[NSString class]] ||
			    bundleIdentifier.length == 0 || executable.length == 0) {
				continue;
			}
			if ([bundleIdentifier isEqualToString:@"com.angelss.dockscroll.app"] ||
			    [seen containsObject:bundleIdentifier]) {
				continue;
			}

			id displayName = info[@"CFBundleDisplayName"];
			if (![displayName isKindOfClass:[NSString class]] || [displayName length] == 0) {
				displayName = info[@"CFBundleName"];
			}
			if (![displayName isKindOfClass:[NSString class]] || [displayName length] == 0) {
				displayName = [name stringByDeletingPathExtension];
			}

			[seen addObject:bundleIdentifier];
			[apps addObject:@{
				@"id" : bundleIdentifier,
				@"name" : displayName,
				@"system" : @([directory isEqualToString:@"/Applications"]),
			}];
		}
	}
	return apps;
}

static NSArray<NSDictionary *> *DSInstalledApplications(void) {
	NSMutableArray<NSDictionary *> *apps = [NSMutableArray array];
	NSMutableSet<NSString *> *seen = [NSMutableSet set];

	Class workspaceClass = NSClassFromString(@"LSApplicationWorkspace");
	if (workspaceClass) {
		SEL defaultSelector = @selector(defaultWorkspace);
		if ([workspaceClass respondsToSelector:defaultSelector]) {
			id workspace = ((id (*)(id, SEL))objc_msgSend)(workspaceClass, defaultSelector);
			NSArray *proxies = nil;

			SEL allSelectors[] = {
			    @selector(allInstalledApplications),
			    @selector(allApplications),
			};
			for (NSUInteger i = 0; i < sizeof(allSelectors) / sizeof(allSelectors[0]); i++) {
				if ([workspace respondsToSelector:allSelectors[i]]) {
					id result = ((id (*)(id, SEL))objc_msgSend)(workspace, allSelectors[i]);
					if ([result isKindOfClass:[NSArray class]]) {
						proxies = result;
						break;
					}
					if ([result isKindOfClass:[NSSet class]]) {
						proxies = [(NSSet *)result allObjects];
						break;
					}
				}
			}

			for (id proxy in proxies) {
				NSString *bundleIdentifier = DSPickerString(proxy, @selector(bundleIdentifier));
				if (bundleIdentifier.length == 0 ||
				    [bundleIdentifier isEqualToString:@"com.angelss.dockscroll.app"] ||
				    [seen containsObject:bundleIdentifier]) {
					continue;
				}

				SEL launchSelector = @selector(isLaunchable);
				if ([proxy respondsToSelector:launchSelector]) {
					BOOL launchable = ((BOOL (*)(id, SEL))objc_msgSend)(proxy, launchSelector);
					if (!launchable) {
						continue;
					}
				}

				NSString *type = DSPickerString(proxy, @selector(applicationType));
				if ([type containsString:@"Hidden"]) {
					continue;
				}

				NSString *name = DSPickerString(proxy, @selector(localizedName));
				if (name.length == 0) {
					name = bundleIdentifier;
				}

				[seen addObject:bundleIdentifier];
				[apps addObject:@{
					@"id" : bundleIdentifier,
					@"name" : name,
					@"system" : @([type isEqualToString:@"System"]),
				}];
			}
		}
	}

	// Дополняем список тем, что реально лежит в /Applications и
	// /var/jb/Applications: LaunchServices иногда не показывает rootless-приложения.
	for (NSDictionary *app in DSScanApplicationDirectories()) {
		NSString *bundleIdentifier = app[@"id"];
		if ([bundleIdentifier isKindOfClass:[NSString class]] &&
		    ![seen containsObject:bundleIdentifier]) {
			[seen addObject:bundleIdentifier];
			[apps addObject:app];
		}
	}

	[apps sortUsingComparator:^NSComparisonResult(NSDictionary *left, NSDictionary *right) {
		return [left[@"name"] localizedStandardCompare:right[@"name"]];
	}];
	return apps;
}

static UIImage *DSPickerIcon(NSString *bundleIdentifier) {
	UIImage *image = nil;
	SEL selector = @selector(_applicationIconImageForBundleIdentifier:format:scale:);
	if ([[UIImage class] respondsToSelector:selector]) {
		image = ((id (*)(id, SEL, id, NSUInteger, CGFloat))objc_msgSend)(
		    [UIImage class], selector, bundleIdentifier, 1, [UIScreen mainScreen].scale);
	}
	if (!image) {
		image = [UIImage systemImageNamed:@"app.fill"];
		image = [image imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
	}
	return image;
}

#pragma mark - Контроллер выбора приложений

@interface DSPickerController () <UISearchResultsUpdating>
@property (nonatomic, strong) NSArray<NSDictionary *> *allApps;
@property (nonatomic, strong) NSArray<NSDictionary *> *filteredApps;
@property (nonatomic, strong) NSMutableArray<NSString *> *selected;
@property (nonatomic, strong) UISearchController *searchController;
@end

@implementation DSPickerController

- (void)viewDidLoad {
	[super viewDidLoad];

	self.title = @"Приложения в доке";
	self.selected = [NSMutableArray array];
	for (id value in self.selectedBundleIDs) {
		if ([value isKindOfClass:[NSString class]] && [value length] > 0 &&
		    ![self.selected containsObject:value]) {
			[self.selected addObject:value];
		}
	}

	self.allApps = DSInstalledApplications();
	self.filteredApps = self.allApps;

	self.searchController = [[UISearchController alloc] initWithSearchResultsController:nil];
	self.searchController.searchResultsUpdater = self;
	self.searchController.obscuresBackgroundDuringPresentation = NO;
	self.searchController.searchBar.placeholder = @"Поиск приложения";
	self.navigationItem.searchController = self.searchController;
	self.navigationItem.hidesSearchBarWhenScrolling = NO;
	self.definesPresentationContext = YES;

	self.navigationItem.rightBarButtonItem =
	    [[UIBarButtonItem alloc] initWithTitle:@"Очистить"
	                                     style:UIBarButtonItemStylePlain
	                                    target:self
	                                    action:@selector(clearSelection:)];
	self.navigationItem.rightBarButtonItem.enabled = self.selected.count > 0;

	self.tableView.rowHeight = 56.0;
}

- (void)viewWillAppear:(BOOL)animated {
	[super viewWillAppear:animated];
	self.navigationItem.rightBarButtonItem.enabled = self.selected.count > 0;
}

- (void)updateSearchResultsForSearchController:(UISearchController *)searchController {
	NSString *query = searchController.searchBar.text;
	if (query.length == 0) {
		self.filteredApps = self.allApps;
	} else {
		NSMutableArray<NSDictionary *> *filtered = [NSMutableArray array];
		for (NSDictionary *app in self.allApps) {
			NSString *name = app[@"name"];
			NSString *identifier = app[@"id"];
			if ([name localizedCaseInsensitiveContainsString:query] ||
			    [identifier localizedCaseInsensitiveContainsString:query]) {
				[filtered addObject:app];
			}
		}
		self.filteredApps = filtered;
	}
	[self.tableView reloadData];
}

#pragma mark - Таблица

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
	return 1;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
	return self.filteredApps.count;
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
	if (self.allApps.count == 0) {
		return @"Не удалось получить список приложений. Проверьте, что установлен uicache и LaunchServices видит приложения.";
	}
	return @"Нажмите на приложение, чтобы добавить его в док или убрать. Изменения сохраняются сразу.";
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
	static NSString *identifier = @"DSAppCell";
	UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:identifier];
	if (!cell) {
		cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:identifier];
		cell.imageView.contentMode = UIViewContentModeScaleAspectFit;
		cell.imageView.tintColor = [UIColor secondaryLabelColor];
		cell.detailTextLabel.textColor = [UIColor secondaryLabelColor];
	}

	NSDictionary *app = self.filteredApps[indexPath.row];
	NSString *bundleIdentifier = app[@"id"];

	cell.textLabel.text = app[@"name"];
	cell.detailTextLabel.text = [app[@"system"] boolValue] ? @"Системное приложение" : bundleIdentifier;
	cell.imageView.image = DSPickerIcon(bundleIdentifier);
	cell.accessoryType = [self.selected containsObject:bundleIdentifier]
	                         ? UITableViewCellAccessoryCheckmark
	                         : UITableViewCellAccessoryNone;
	cell.tintColor = [UIColor systemBlueColor];
	return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
	[tableView deselectRowAtIndexPath:indexPath animated:YES];

	NSDictionary *app = self.filteredApps[indexPath.row];
	NSString *bundleIdentifier = app[@"id"];
	if (bundleIdentifier.length == 0) {
		return;
	}

	if ([self.selected containsObject:bundleIdentifier]) {
		[self.selected removeObject:bundleIdentifier];
	} else {
		[self.selected addObject:bundleIdentifier];
	}

	[tableView reloadRowsAtIndexPaths:@[ indexPath ] withRowAnimation:UITableViewRowAnimationNone];
	self.navigationItem.rightBarButtonItem.enabled = self.selected.count > 0;

	if (self.selectionChanged) {
		self.selectionChanged([self.selected copy]);
	}
}

#pragma mark - Очистка

- (void)clearSelection:(id)sender {
	if (self.selected.count == 0) {
		return;
	}

	UIAlertController *alert = [UIAlertController
	    alertControllerWithTitle:@"Убрать все приложения?"
	                     message:@"В доке останутся только системные приложения."
	              preferredStyle:UIAlertControllerStyleAlert];
	[alert addAction:[UIAlertAction actionWithTitle:@"Отмена"
	                                         style:UIAlertActionStyleCancel
	                                       handler:nil]];
	[alert addAction:[UIAlertAction actionWithTitle:@"Убрать"
	                                         style:UIAlertActionStyleDestructive
	                                       handler:^(UIAlertAction *action) {
		                                       [self.selected removeAllObjects];
		                                       [self.tableView reloadData];
		                                       self.navigationItem.rightBarButtonItem.enabled = NO;
		                                       if (self.selectionChanged) {
			                                       self.selectionChanged(@[]);
		                                       }
	                                       }]];
	[self presentViewController:alert animated:YES completion:nil];
}

@end
