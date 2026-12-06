#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>

/*
 * Общие настройки DockScroll.
 *
 * Приложение пишет plist напрямую в /var/mobile/Library/Preferences,
 * а твик в SpringBoard читает этот же файл. Так настройки доходят
 * даже тогда, когда cfprefsd ещё не успел синхронизировать домен.
 */

extern NSString *const DSPrefsDomain;
extern NSString *const DSPrefsPath;
extern NSString *const DSReloadNotificationName;

extern NSString *const DSPrefKeyEnabled;
extern NSString *const DSPrefKeyIncludeSystemDock;
extern NSString *const DSPrefKeyExtraApps;
extern NSString *const DSPrefKeyShowLabels;
extern NSString *const DSPrefKeyIconsPerScreen;
extern NSString *const DSPrefKeyIconSize;
extern NSString *const DSPrefKeyEdgeFade;
extern NSString *const DSPrefKeyPaging;

NSDictionary *DSDefaultPrefs(void);

/* Возвращает копию настроек с уже подставленными значениями по умолчанию. */
NSMutableDictionary *DSReadPrefs(void);

void DSInvalidatePrefsCache(void);

/* Сохраняет настройки, пишет plist и рассылает Darwin-уведомление. */
void DSSavePrefs(NSDictionary *prefs);

/* Удаляет plist и возвращает значения по умолчанию. */
void DSResetPrefs(void);

void DSNotifyReload(void);

BOOL DSPrefBool(NSDictionary *prefs, NSString *key, BOOL fallback);
NSInteger DSPrefInteger(NSDictionary *prefs, NSString *key, NSInteger fallback);
CGFloat DSPrefFloat(NSDictionary *prefs, NSString *key, CGFloat fallback);
NSArray *DSPrefArray(NSDictionary *prefs, NSString *key);
