#import "DSPrefs.h"

#import <CoreFoundation/CoreFoundation.h>

NSString *const DSPrefsDomain = @"com.angelss.dockscroll";
NSString *const DSPrefsPath = @"/var/mobile/Library/Preferences/com.angelss.dockscroll.plist";
NSString *const DSReloadNotificationName = @"com.angelss.dockscroll/ReloadPrefs";

NSString *const DSPrefKeyEnabled = @"Enabled";
NSString *const DSPrefKeyIncludeSystemDock = @"IncludeSystemDock";
NSString *const DSPrefKeyExtraApps = @"ExtraApps";
NSString *const DSPrefKeyShowLabels = @"ShowLabels";
NSString *const DSPrefKeyIconsPerScreen = @"IconsPerScreen";
NSString *const DSPrefKeyIconSize = @"IconSize";
NSString *const DSPrefKeyEdgeFade = @"EdgeFade";
NSString *const DSPrefKeyPaging = @"Paging";

NSDictionary *DSDefaultPrefs(void) {
	static NSDictionary *defaults;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		defaults = @{
			DSPrefKeyEnabled           : @YES,
			DSPrefKeyIncludeSystemDock : @YES,
			DSPrefKeyExtraApps         : @[],
			DSPrefKeyShowLabels        : @NO,
			DSPrefKeyIconsPerScreen    : @4,
			DSPrefKeyIconSize          : @60.0,
			DSPrefKeyEdgeFade          : @YES,
			DSPrefKeyPaging            : @NO,
		};
	});
	return defaults;
}

static NSMutableDictionary *gPrefsCache = nil;

NSMutableDictionary *DSReadPrefs(void) {
	@synchronized (DSPrefsPath) {
		if (gPrefsCache) {
			return [gPrefsCache mutableCopy];
		}

		NSMutableDictionary *merged = [DSDefaultPrefs() mutableCopy];
		NSDictionary *disk = [NSDictionary dictionaryWithContentsOfFile:DSPrefsPath];
		if ([disk isKindOfClass:[NSDictionary class]] && disk.count > 0) {
			[merged addEntriesFromDictionary:disk];
		}

		gPrefsCache = [merged mutableCopy];
		return [merged mutableCopy];
	}
}

void DSInvalidatePrefsCache(void) {
	@synchronized (DSPrefsPath) {
		gPrefsCache = nil;
	}
}

void DSNotifyReload(void) {
	CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
	                                     (__bridge CFStringRef)DSReloadNotificationName,
	                                     NULL, NULL, true);
}

void DSSavePrefs(NSDictionary *prefs) {
	if (![prefs isKindOfClass:[NSDictionary class]]) {
		return;
	}

	NSMutableDictionary *merged = [DSDefaultPrefs() mutableCopy];
	[merged addEntriesFromDictionary:prefs];

	NSFileManager *fm = [NSFileManager defaultManager];
	NSString *dir = [DSPrefsPath stringByDeletingLastPathComponent];
	if (![fm fileExistsAtPath:dir]) {
		[fm createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:NULL];
	}

	NSData *data = [NSPropertyListSerialization dataWithPropertyList:merged
	                                                          format:NSPropertyListXMLFormat_v1_0
	                                                         options:0
	                                                           error:NULL];
	if (data) {
		[data writeToFile:DSPrefsPath atomically:YES];
	}

	DSInvalidatePrefsCache();
	DSNotifyReload();
}

void DSResetPrefs(void) {
	[[NSFileManager defaultManager] removeItemAtPath:DSPrefsPath error:NULL];
	DSInvalidatePrefsCache();
	DSNotifyReload();
}

BOOL DSPrefBool(NSDictionary *prefs, NSString *key, BOOL fallback) {
	id value = prefs[key];
	return [value respondsToSelector:@selector(boolValue)] ? [value boolValue] : fallback;
}

NSInteger DSPrefInteger(NSDictionary *prefs, NSString *key, NSInteger fallback) {
	id value = prefs[key];
	return [value respondsToSelector:@selector(integerValue)] ? [value integerValue] : fallback;
}

CGFloat DSPrefFloat(NSDictionary *prefs, NSString *key, CGFloat fallback) {
	id value = prefs[key];
	return [value respondsToSelector:@selector(doubleValue)] ? (CGFloat)[value doubleValue] : fallback;
}

NSArray *DSPrefArray(NSDictionary *prefs, NSString *key) {
	id value = prefs[key];
	return [value isKindOfClass:[NSArray class]] ? value : @[];
}
