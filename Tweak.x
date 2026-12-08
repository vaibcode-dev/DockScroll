/*
 * DockScroll — прокручиваемый док для iPhone 7 / iOS 15.x (rootless).
 *
 * Идея простая: не трогаем сетку SBIconListView, а кладём поверх нативного
 * дока свой горизонтальный UIScrollView. Нативный список иконок прячем.
 * В свой список попадают приложения из системного дока (если включено)
 * и приложения, выбранные в DockScroll.app.
 *
 * При входе в режим редактирования (иконки «трясутся») показываем нативный
 * док обратно, чтобы можно было пользоваться штатным редактированием.
 */

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <CoreFoundation/CoreFoundation.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <math.h>

#import "shared/DSPrefs.h"

#pragma mark - Приватные интерфейсы SpringBoard

@class SBDockView, SBDockIconListView, SBIconModel;

@interface SBDockView : UIView
- (SBDockIconListView *)dockListView;
- (CGRect)dockListViewFrame;
@end

@interface SBDockIconListView : UIView
@property (nonatomic, copy) NSArray *icons;
@end

@interface SBIcon : NSObject
@property (nonatomic, copy, readonly) NSString *displayName;
- (NSString *)applicationBundleID;
- (NSString *)leafIdentifier;
- (UIImage *)getIconImage:(NSUInteger)variant;
- (void)launchFromLocation:(NSInteger)location context:(id)context;
@end

@interface SBIconModel : NSObject
- (SBIcon *)applicationIconForBundleIdentifier:(NSString *)bundleIdentifier;
@end

@interface SBIconController : NSObject
+ (instancetype)sharedInstance;
@property (nonatomic, readonly) SBIconModel *model;
@property (nonatomic, readonly) id iconManager;
- (BOOL)isEditing;
@end

@interface SBHIconManager : NSObject
@property (nonatomic, readonly) SBDockIconListView *dockListView;
@end

@interface UIImage (DockScrollPrivate)
+ (UIImage *)_applicationIconImageForBundleIdentifier:(NSString *)bundleIdentifier
                                               format:(NSUInteger)format
                                                scale:(CGFloat)scale;
@end

#pragma mark - Вспомогательные функции

static NSString *DSStringFromMessage(id object, SEL selector) {
	if (!object || ![object respondsToSelector:selector]) {
		return nil;
	}
	id value = ((id (*)(id, SEL))objc_msgSend)(object, selector);
	return [value isKindOfClass:[NSString class]] ? (NSString *)value : nil;
}

static id DSIconController(void) {
	Class cls = NSClassFromString(@"SBIconController");
	if (!cls) {
		return nil;
	}
	SEL selector = @selector(sharedInstance);
	if (![cls respondsToSelector:selector]) {
		return nil;
	}
	return ((id (*)(id, SEL))objc_msgSend)(cls, selector);
}

static SBIconModel *DSIconModel(void) {
	id controller = DSIconController();
	SEL selector = @selector(model);
	if (controller && [controller respondsToSelector:selector]) {
		id model = ((id (*)(id, SEL))objc_msgSend)(controller, selector);
		if (model) {
			return model;
		}
	}

	// На iOS 15 модель часто живёт внутри SBHIconManager.
	SEL managerSelector = @selector(iconManager);
	if (controller && [controller respondsToSelector:managerSelector]) {
		id manager = ((id (*)(id, SEL))objc_msgSend)(controller, managerSelector);
		SEL modelSelector = @selector(iconModel);
		if (manager && [manager respondsToSelector:modelSelector]) {
			id model = ((id (*)(id, SEL))objc_msgSend)(manager, modelSelector);
			if (model) {
				return model;
			}
		}
	}

	return nil;
}

static NSHashTable *DSDockViews(void);
static UIView *DSNativeDockList(SBDockView *dockView);

static BOOL DSObjectIsEditing(id object) {
	SEL selector = @selector(isEditing);
	if (!object || ![object respondsToSelector:selector]) {
		return NO;
	}
	return ((BOOL (*)(id, SEL))objc_msgSend)(object, selector);
}

static BOOL DSIsEditing(void) {
	id controller = DSIconController();
	if (DSObjectIsEditing(controller)) {
		return YES;
	}

	// На iOS 15 состояние редактирования хранит SBHIconManager.
	SEL managerSelector = @selector(iconManager);
	if (controller && [controller respondsToSelector:managerSelector]) {
		id manager = ((id (*)(id, SEL))objc_msgSend)(controller, managerSelector);
		if (DSObjectIsEditing(manager)) {
			return YES;
		}
	}

	// Запасной вариант — спросить сам список иконок дока.
	for (SBDockView *dockView in [DSDockViews() allObjects]) {
		UIView *list = DSNativeDockList(dockView);
		if (DSObjectIsEditing(list)) {
			return YES;
		}
	}

	return NO;
}

static SBIcon *DSApplicationIcon(NSString *bundleIdentifier) {
	if (bundleIdentifier.length == 0) {
		return nil;
	}
	SBIconModel *model = DSIconModel();
	SEL selector = @selector(applicationIconForBundleIdentifier:);
	if (model && [model respondsToSelector:selector]) {
		return ((id (*)(id, SEL, id))objc_msgSend)(model, selector, bundleIdentifier);
	}
	return nil;
}

// Кэши: иконки и названия не меняются, а стоят дорого. Без кэша каждый
// пересбор дока (а он случается при каждом layout) грузит иконки заново —
// отсюда лаги при запуске приложений из дока.
static NSMutableDictionary<NSString *, NSString *> *DSNameCache(void) {
	static NSMutableDictionary *cache;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		cache = [NSMutableDictionary dictionary];
	});
	return cache;
}

static NSCache<NSString *, UIImage *> *DSIconImageCache(void) {
	static NSCache *cache;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		cache = [[NSCache alloc] init];
		cache.countLimit = 256;
	});
	return cache;
}

static NSString *DSDisplayNameForBundleID(NSString *bundleIdentifier) {
	if (bundleIdentifier.length == 0) {
		return nil;
	}

	NSString *cached = DSNameCache()[bundleIdentifier];
	if (cached.length > 0) {
		return cached;
	}

	SBIcon *icon = DSApplicationIcon(bundleIdentifier);
	NSString *name = DSStringFromMessage(icon, @selector(displayName));
	if (name.length > 0) {
		DSNameCache()[bundleIdentifier] = name;
		return name;
	}

	// Запасной вариант — LSApplicationProxy.localizedName.
	Class workspaceClass = NSClassFromString(@"LSApplicationWorkspace");
	if (workspaceClass) {
		SEL defaultSelector = @selector(defaultWorkspace);
		if ([workspaceClass respondsToSelector:defaultSelector]) {
			id workspace = ((id (*)(id, SEL))objc_msgSend)(workspaceClass, defaultSelector);
			SEL proxySelector = @selector(applicationProxyForIdentifier:);
			if (workspace && [workspace respondsToSelector:proxySelector]) {
				id proxy = ((id (*)(id, SEL, id))objc_msgSend)(workspace, proxySelector, bundleIdentifier);
				NSString *localized = DSStringFromMessage(proxy, @selector(localizedName));
				if (localized.length > 0) {
					DSNameCache()[bundleIdentifier] = localized;
					return localized;
				}
			}
		}
	}

	DSNameCache()[bundleIdentifier] = bundleIdentifier;
	return bundleIdentifier;
}

static UIImage *DSApplicationImage(NSString *bundleIdentifier) {
	if (bundleIdentifier.length == 0) {
		return nil;
	}

	UIImage *cached = [DSIconImageCache() objectForKey:bundleIdentifier];
	if (cached) {
		return cached;
	}

	UIImage *image = nil;
	SEL imageSelector = @selector(_applicationIconImageForBundleIdentifier:format:scale:);
	if ([[UIImage class] respondsToSelector:imageSelector]) {
		image = ((id (*)(id, SEL, id, NSUInteger, CGFloat))objc_msgSend)(
		    [UIImage class], imageSelector, bundleIdentifier, 2, [UIScreen mainScreen].scale);
	}

	if (!image) {
		SBIcon *icon = DSApplicationIcon(bundleIdentifier);
		SEL fallbackSelector = @selector(getIconImage:);
		if (icon && [icon respondsToSelector:fallbackSelector]) {
			image = ((id (*)(id, SEL, NSUInteger))objc_msgSend)(icon, fallbackSelector, 2);
		}
	}

	if (!image) {
		image = [UIImage systemImageNamed:@"app.fill"];
		image = [image imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
	}

	if (image) {
		[DSIconImageCache() setObject:image forKey:bundleIdentifier];
	}
	return image;
}

static void DSLaunchBundleID(NSString *bundleIdentifier) {
	if (bundleIdentifier.length == 0) {
		return;
	}

	BOOL opened = NO;
	Class workspaceClass = NSClassFromString(@"LSApplicationWorkspace");
	if (workspaceClass) {
		SEL defaultSelector = @selector(defaultWorkspace);
		if ([workspaceClass respondsToSelector:defaultSelector]) {
			id workspace = ((id (*)(id, SEL))objc_msgSend)(workspaceClass, defaultSelector);

			SEL selectors[] = {
			    @selector(openApplicationWithBundleID:),
			    @selector(openApplicationWithBundleIdentifier:),
			};
			for (NSUInteger i = 0; i < sizeof(selectors) / sizeof(selectors[0]); i++) {
				if ([workspace respondsToSelector:selectors[i]]) {
					opened = ((BOOL (*)(id, SEL, id))objc_msgSend)(workspace, selectors[i],
					                                             bundleIdentifier);
					if (opened) {
						return;
					}
				}
			}
		}
	}

	if (opened) {
		return;
	}

	// Крайний случай: запуск через иконку SpringBoard.
	SBIcon *icon = DSApplicationIcon(bundleIdentifier);
	SEL launchSelector = @selector(launchFromLocation:context:);
	if (icon && [icon respondsToSelector:launchSelector]) {
		((void (*)(id, SEL, NSInteger, id))objc_msgSend)(icon, launchSelector, 0, nil);
	}
}

static UIView *DSFindSubviewOfClass(UIView *root, Class targetClass);
static void DSScheduleDockRefresh(NSTimeInterval delay);

static UIView *DSNativeDockList(SBDockView *dockView) {
	if (!dockView) {
		return nil;
	}
	SEL selector = @selector(dockListView);
	if ([dockView respondsToSelector:selector]) {
		id list = ((id (*)(id, SEL))objc_msgSend)(dockView, selector);
		if ([list isKindOfClass:[UIView class]]) {
			return list;
		}
	}

	// На всякий случай — прямой доступ к ивару _iconListView.
	Ivar ivar = class_getInstanceVariable([dockView class], "_iconListView");
	if (ivar) {
		id list = object_getIvar(dockView, ivar);
		if ([list isKindOfClass:[UIView class]]) {
			return list;
		}
	}

	// Последний запасной вариант — найти список по классу в поддереве.
	Class listClass = NSClassFromString(@"SBDockIconListView");
	if (listClass) {
		UIView *found = DSFindSubviewOfClass(dockView, listClass);
		if (found) {
			return found;
		}
	}
	return nil;
}

static NSArray *DSDockIcons(SBDockView *dockView, BOOL *enumeratedOK) {
	if (enumeratedOK) {
		*enumeratedOK = NO;
	}

	SEL iconsSelector = @selector(icons);
	UIView *list = DSNativeDockList(dockView);
	if (list && [list respondsToSelector:iconsSelector]) {
		id icons = ((id (*)(id, SEL))objc_msgSend)(list, iconsSelector);
		if ([icons isKindOfClass:[NSArray class]]) {
			if (enumeratedOK) {
				*enumeratedOK = YES;
			}
			if ([icons count] > 0) {
				return icons;
			}
		}
	}

	id controller = DSIconController();
	SEL controllerDockSelector = @selector(dockListView);
	if (controller && [controller respondsToSelector:controllerDockSelector]) {
		id dockList = ((id (*)(id, SEL))objc_msgSend)(controller, controllerDockSelector);
		if (dockList && [dockList respondsToSelector:iconsSelector]) {
			id icons = ((id (*)(id, SEL))objc_msgSend)(dockList, iconsSelector);
			if ([icons isKindOfClass:[NSArray class]]) {
				if (enumeratedOK) {
					*enumeratedOK = YES;
				}
				if ([icons count] > 0) {
					return icons;
				}
			}
		}
	}

	SEL managerSelector = @selector(iconManager);
	if (controller && [controller respondsToSelector:managerSelector]) {
		id manager = ((id (*)(id, SEL))objc_msgSend)(controller, managerSelector);
		SEL dockSelector = @selector(dockListView);
		if (manager && [manager respondsToSelector:dockSelector]) {
			id dockList = ((id (*)(id, SEL))objc_msgSend)(manager, dockSelector);
			if (dockList && [dockList respondsToSelector:iconsSelector]) {
				id icons = ((id (*)(id, SEL))objc_msgSend)(dockList, iconsSelector);
				if ([icons isKindOfClass:[NSArray class]]) {
					if (enumeratedOK) {
						*enumeratedOK = YES;
					}
					if ([icons count] > 0) {
						return icons;
					}
				}
			}
		}
	}

	return @[];
}

static NSArray<NSString *> *DSSystemDockBundleIDs(SBDockView *dockView) {
	// Во время переходов (запуск/выход из приложения, respring) список
	// иконок на миг может оказаться пустым. Запоминаем последний удачный
	// набор и не пересобираем док из-за пустого ответа.
	static NSArray<NSString *> *lastKnownIDs;

	BOOL enumeratedOK = NO;
	NSArray *icons = DSDockIcons(dockView, &enumeratedOK);
	if (!enumeratedOK) {
		return lastKnownIDs ?: @[];
	}

	NSMutableArray<NSString *> *result = [NSMutableArray array];
	for (id icon in icons) {
		NSString *bundleIdentifier = nil;
		SEL selectors[] = {
		    @selector(applicationBundleID),
		    @selector(leafIdentifier),
		};
		for (NSUInteger i = 0; i < sizeof(selectors) / sizeof(selectors[0]); i++) {
			NSString *value = DSStringFromMessage(icon, selectors[i]);
			if (value.length > 0) {
				bundleIdentifier = value;
				break;
			}
		}
		if (bundleIdentifier.length > 0 && ![result containsObject:bundleIdentifier]) {
			[result addObject:bundleIdentifier];
		}
	}

	if (result.count > 0) {
		lastKnownIDs = [result copy];
	}
	return result;
}

static CGRect DSOverlayFrame(SBDockView *dockView, UIView *nativeList) {
	CGRect frame = CGRectZero;

	if (nativeList && [nativeList isDescendantOfView:dockView]) {
		frame = [nativeList convertRect:nativeList.bounds toView:dockView];
	}

	if ((frame.size.width < 2.0 || frame.size.height < 2.0) &&
	    [dockView respondsToSelector:@selector(dockListViewFrame)]) {
		frame = ((CGRect (*)(id, SEL))objc_msgSend)(dockView, @selector(dockListViewFrame));
	}

	if (frame.size.width < 2.0 || frame.size.height < 2.0) {
		frame = dockView.bounds;
	}

	CGRect clipped = CGRectIntersection(frame, dockView.bounds);
	if (!CGRectIsNull(clipped) && clipped.size.width > 2.0 && clipped.size.height > 2.0) {
		frame = clipped;
	}
	return frame;
}

static void DSAddUniqueBundleID(NSMutableArray<NSString *> *array, id value) {
	if (![value isKindOfClass:[NSString class]]) {
		return;
	}
	NSString *bundleIdentifier = (NSString *)value;
	if (bundleIdentifier.length == 0 || [array containsObject:bundleIdentifier]) {
		return;
	}
	[array addObject:bundleIdentifier];
}

static NSHashTable *DSDockViews(void) {
	static NSHashTable *table;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		table = [NSHashTable weakObjectsHashTable];
	});
	return table;
}

static UIView *DSFindSubviewOfClass(UIView *root, Class targetClass) {
	if (!root || !targetClass) {
		return nil;
	}
	if ([root isKindOfClass:targetClass]) {
		return root;
	}
	for (UIView *subview in root.subviews) {
		UIView *found = DSFindSubviewOfClass(subview, targetClass);
		if (found) {
			return found;
		}
	}
	return nil;
}

#pragma mark - Иконка в доке

@interface DSDockIconView : UIControl
@property (nonatomic, copy) NSString *bundleIdentifier;
@property (nonatomic, copy) NSString *displayName;
@property (nonatomic, strong) UIImageView *imageView;
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, assign) CGFloat iconSide;
@property (nonatomic, assign) BOOL showsLabel;
- (instancetype)initWithBundleID:(NSString *)bundleIdentifier title:(NSString *)title;
@end

@implementation DSDockIconView

- (instancetype)initWithBundleID:(NSString *)bundleIdentifier title:(NSString *)title {
	self = [super initWithFrame:CGRectZero];
	if (self) {
		_bundleIdentifier = [bundleIdentifier copy];
		_displayName = [title copy];
		_iconSide = 60.0;
		_showsLabel = NO;

		self.backgroundColor = [UIColor clearColor];
		self.opaque = NO;
		self.isAccessibilityElement = YES;
		self.accessibilityLabel = title;
		self.accessibilityTraits = UIAccessibilityTraitButton;

		_imageView = [[UIImageView alloc] initWithFrame:CGRectZero];
		_imageView.contentMode = UIViewContentModeScaleAspectFit;
		_imageView.userInteractionEnabled = NO;
		_imageView.tintColor = [UIColor whiteColor];
		_imageView.image = DSApplicationImage(bundleIdentifier);
		[self addSubview:_imageView];

		_titleLabel = [[UILabel alloc] initWithFrame:CGRectZero];
		_titleLabel.text = title;
		_titleLabel.textAlignment = NSTextAlignmentCenter;
		_titleLabel.textColor = [UIColor whiteColor];
		_titleLabel.font = [UIFont systemFontOfSize:10.5 weight:UIFontWeightMedium];
		_titleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
		_titleLabel.numberOfLines = 1;
		_titleLabel.userInteractionEnabled = NO;
		_titleLabel.hidden = YES;
		_titleLabel.layer.shadowColor = [UIColor blackColor].CGColor;
		_titleLabel.layer.shadowOpacity = 0.9f;
		_titleLabel.layer.shadowRadius = 2.0f;
		_titleLabel.layer.shadowOffset = CGSizeMake(0.0f, 1.0f);
		[self addSubview:_titleLabel];
	}
	return self;
}

- (void)setShowsLabel:(BOOL)showsLabel {
	_showsLabel = showsLabel;
	_titleLabel.hidden = !showsLabel;
	[self setNeedsLayout];
}

- (void)setIconSide:(CGFloat)iconSide {
	_iconSide = iconSide;
	[self setNeedsLayout];
}

- (void)setHighlighted:(BOOL)highlighted {
	[super setHighlighted:highlighted];
	self.alpha = highlighted ? 0.62 : 1.0;
}

- (void)layoutSubviews {
	[super layoutSubviews];

	CGFloat width = self.bounds.size.width;
	CGFloat height = self.bounds.size.height;
	if (width <= 0.0 || height <= 0.0) {
		return;
	}

	CGFloat labelHeight = self.showsLabel ? 14.0 : 0.0;
	CGFloat side = MIN(self.iconSide, MIN(width - 4.0, height - labelHeight - 2.0));
	side = MAX(side, 18.0);

	CGFloat totalHeight = side + labelHeight;
	CGFloat top = (height - totalHeight) / 2.0;
	if (top < 0.0) {
		top = 0.0;
	}

	_imageView.frame = CGRectMake((width - side) / 2.0, top, side, side);
	if (self.showsLabel) {
		_titleLabel.frame = CGRectMake(1.0, top + side + 1.0, width - 2.0, labelHeight - 1.0);
	} else {
		_titleLabel.frame = CGRectZero;
	}
}

@end

#pragma mark - Прокручиваемый контейнер

@interface DSDockScrollView : UIScrollView
@end

@implementation DSDockScrollView

- (void)setContentOffset:(CGPoint)contentOffset {
	contentOffset.y = 0.0;
	[super setContentOffset:contentOffset];
}

- (void)setContentOffset:(CGPoint)contentOffset animated:(BOOL)animated {
	contentOffset.y = 0.0;
	[super setContentOffset:contentOffset animated:animated];
}

- (BOOL)touchesShouldCancelInContentView:(UIView *)view {
	return YES;
}

- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)gestureRecognizer {
	if (gestureRecognizer == self.panGestureRecognizer) {
		CGPoint velocity = [self.panGestureRecognizer velocityInView:self];
		CGPoint translation = [self.panGestureRecognizer translationInView:self];
		// Вертикальные жесты (например, свайп вверх от нижнего края) не
		// должны перехватываться доком. Смотрим и скорость, и уже накопленное
		// смещение: в самом начале жеста скорость может быть нулевой.
		if (fabs(velocity.y) > fabs(velocity.x) * 1.15 ||
		    fabs(translation.y) > fabs(translation.x) * 1.15) {
			return NO;
		}
	}
	return YES;
}

@end

#pragma mark - Оверлей дока

@interface DSDockOverlay : UIView
@property (nonatomic, weak) SBDockView *dockView;
@property (nonatomic, strong) DSDockScrollView *scrollView;
@property (nonatomic, strong) NSMutableArray<DSDockIconView *> *iconViews;
@property (nonatomic, copy) NSArray<NSString *> *bundleIDs;
@property (nonatomic, assign) BOOL showsLabels;
@property (nonatomic, assign) CGFloat iconSize;
@property (nonatomic, assign) NSInteger iconsPerScreen;
@property (nonatomic, assign) BOOL paging;
@property (nonatomic, assign) BOOL edgeFade;
@property (nonatomic, assign) BOOL pagePriorityConfigured;
@property (nonatomic, strong) CAGradientLayer *fadeLayer;
- (instancetype)initWithDockView:(SBDockView *)dockView;
- (void)reloadForce:(BOOL)force;
@end

@implementation DSDockOverlay

- (instancetype)initWithDockView:(SBDockView *)dockView {
	self = [super initWithFrame:CGRectZero];
	if (self) {
		_dockView = dockView;
		_iconViews = [NSMutableArray array];
		_bundleIDs = @[];
		_iconsPerScreen = 4;
		_iconSize = 60.0;

		self.backgroundColor = [UIColor clearColor];
		self.opaque = NO;
		self.clipsToBounds = YES;

		_scrollView = [[DSDockScrollView alloc] initWithFrame:CGRectZero];
		_scrollView.backgroundColor = [UIColor clearColor];
		_scrollView.opaque = NO;
		_scrollView.showsHorizontalScrollIndicator = NO;
		_scrollView.showsVerticalScrollIndicator = NO;
		_scrollView.alwaysBounceVertical = NO;
		_scrollView.alwaysBounceHorizontal = NO;
		_scrollView.directionalLockEnabled = YES;
		_scrollView.delaysContentTouches = YES;
		_scrollView.canCancelContentTouches = YES;
		_scrollView.decelerationRate = UIScrollViewDecelerationRateFast;
		_scrollView.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
		[self addSubview:_scrollView];

		_fadeLayer = [CAGradientLayer layer];
		_fadeLayer.startPoint = CGPointMake(0.0, 0.5);
		_fadeLayer.endPoint = CGPointMake(1.0, 0.5);
		_fadeLayer.colors = @[
			(id)[UIColor clearColor].CGColor,
			(id)[UIColor blackColor].CGColor,
			(id)[UIColor blackColor].CGColor,
			(id)[UIColor clearColor].CGColor,
		];
		_fadeLayer.locations = @[ @0.0, @0.08, @0.92, @1.0 ];
	}
	return self;
}

- (void)reloadForce:(BOOL)force {
	SBDockView *dockView = self.dockView;
	if (!dockView) {
		return;
	}

	if (!self.pagePriorityConfigured && self.window) {
		[self configurePageScrollPriority];
	}

	UIView *nativeList = DSNativeDockList(dockView);
	NSDictionary *prefs = DSReadPrefs();
	BOOL enabled = DSPrefBool(prefs, DSPrefKeyEnabled, YES);
	BOOL editing = DSIsEditing();

	// В режиме редактирования отдаём док системе: так работают «тряска»,
	// удаление и перетаскивание штатными средствами.
	if (!enabled || editing) {
		nativeList.hidden = NO;
		self.hidden = YES;
		return;
	}

	CGRect frame = DSOverlayFrame(dockView, nativeList);
	if (!CGRectEqualToRect(self.frame, frame)) {
		self.frame = frame;
	}

	nativeList.hidden = YES;
	BOOL wasHidden = self.hidden;
	self.hidden = NO;
	if (self.superview && self.superview.subviews.lastObject != self) {
		[self.superview bringSubviewToFront:self];
	}
	if (wasHidden) {
		// Выход из режима редактирования: даём доку доехать и
		// раскладываем иконки по окончательному кадру.
		DSScheduleDockRefresh(0.15);
	}

	BOOL includeSystem = DSPrefBool(prefs, DSPrefKeyIncludeSystemDock, YES);
	BOOL showLabels = DSPrefBool(prefs, DSPrefKeyShowLabels, NO);
	NSInteger perScreen = DSPrefInteger(prefs, DSPrefKeyIconsPerScreen, 4);
	perScreen = MAX(1, MIN(5000, perScreen));
	CGFloat iconSize = DSPrefFloat(prefs, DSPrefKeyIconSize, 60.0);
	iconSize = MAX(28.0, MIN(110.0, iconSize));
	BOOL edgeFade = DSPrefBool(prefs, DSPrefKeyEdgeFade, YES);
	BOOL paging = DSPrefBool(prefs, DSPrefKeyPaging, NO);

	NSMutableArray<NSString *> *identifiers = [NSMutableArray array];
	if (includeSystem) {
		for (NSString *bundleIdentifier in DSSystemDockBundleIDs(dockView)) {
			DSAddUniqueBundleID(identifiers, bundleIdentifier);
		}
	}
	for (id bundleIdentifier in DSPrefArray(prefs, DSPrefKeyExtraApps)) {
		// Наличие приложения здесь не проверяем: список мог временно
		// «пропасть» во время переходов SpringBoard, и тогда док
		// пересобирался бы на каждый layout.
		DSAddUniqueBundleID(identifiers, bundleIdentifier);
	}

	// Если список почему-то пуст (например, не удалось прочитать системный
	// док), лучше оставить штатный док, чем показать пустое место.
	if (identifiers.count == 0) {
		nativeList.hidden = NO;
		self.hidden = YES;
		return;
	}

	BOOL structureChanged = force ||
	    ![identifiers isEqualToArray:self.bundleIDs] ||
	    self.showsLabels != showLabels ||
	    fabs(self.iconSize - iconSize) > 0.1 ||
	    self.iconsPerScreen != perScreen ||
	    self.paging != paging ||
	    self.edgeFade != edgeFade;

	self.bundleIDs = identifiers;
	self.showsLabels = showLabels;
	self.iconSize = iconSize;
	self.iconsPerScreen = perScreen;
	self.paging = paging;
	self.edgeFade = edgeFade;

	if (structureChanged) {
		[self rebuildIcons];
	}

	[self setNeedsLayout];
	[self layoutIfNeeded];
}

- (void)rebuildIcons {
	for (DSDockIconView *iconView in self.iconViews) {
		[iconView removeFromSuperview];
	}
	[self.iconViews removeAllObjects];

	NSMutableDictionary<NSString *, NSString *> *nameCache = [NSMutableDictionary dictionary];
	for (NSString *bundleIdentifier in self.bundleIDs) {
		NSString *name = nameCache[bundleIdentifier];
		if (name.length == 0) {
			name = DSDisplayNameForBundleID(bundleIdentifier);
			if (name.length == 0) {
				name = bundleIdentifier;
			}
			nameCache[bundleIdentifier] = name;
		}

		DSDockIconView *iconView = [[DSDockIconView alloc] initWithBundleID:bundleIdentifier title:name];
		iconView.showsLabel = self.showsLabels;
		iconView.iconSide = self.iconSize;
		[iconView addTarget:self
		             action:@selector(iconTapped:)
		   forControlEvents:UIControlEventTouchUpInside];
		[self.scrollView addSubview:iconView];
		[self.iconViews addObject:iconView];
	}
}

- (void)iconTapped:(DSDockIconView *)sender {
	// Немедленный отклик: без него кажется, что тап «не сработал», пока
	// SpringBoard запускает приложение.
	[UIView animateWithDuration:0.08
	                 animations:^{
		                 sender.transform = CGAffineTransformMakeScale(0.88f, 0.88f);
	                 }
	                 completion:^(BOOL finished) {
		                 [UIView animateWithDuration:0.14 animations:^{
			                 sender.transform = CGAffineTransformIdentity;
		                 }];
	                 }];
	DSLaunchBundleID(sender.bundleIdentifier);
}

- (void)configurePageScrollPriority {
	Class pageClass = NSClassFromString(@"SBIconScrollView");
	if (!pageClass) {
		return;
	}
	UIView *container = self.window;
	if (!container) {
		return;
	}
	UIView *found = DSFindSubviewOfClass(container, pageClass);
	if (![found isKindOfClass:[UIScrollView class]]) {
		return;
	}
	UIScrollView *pageScrollView = (UIScrollView *)found;
	if (pageScrollView == self.scrollView) {
		return;
	}
	[pageScrollView.panGestureRecognizer requireGestureRecognizerToFail:self.scrollView.panGestureRecognizer];
	self.pagePriorityConfigured = YES;
}

- (void)layoutSubviews {
	[super layoutSubviews];

	self.scrollView.frame = self.bounds;
	CGFloat width = self.bounds.size.width;
	CGFloat height = self.bounds.size.height;
	if (width <= 0.0 || height <= 0.0) {
		return;
	}

	NSInteger perScreen = MAX(1, MIN(5000, self.iconsPerScreen));
	CGFloat baseStep = width / (CGFloat)perScreen;
	CGFloat side = MIN(self.iconSize, baseStep - 8.0);
	side = MAX(20.0, side);
	if (self.showsLabels) {
		side = MIN(side, height - 17.0);
		side = MAX(18.0, side);
	}
	// Шаг не может быть меньше самой иконки, иначе при больших значениях
	// «иконок на экране» они наезжают друг на друга и выглядят криво.
	CGFloat step = MAX(baseStep, side);

	NSUInteger count = self.iconViews.count;
	CGFloat contentWidth = MAX(width, (CGFloat)count * step);
	CGFloat startX = 0.0;
	if (contentWidth <= width + 0.5) {
		startX = (width - (CGFloat)count * step) / 2.0;
	}

	[self.iconViews enumerateObjectsUsingBlock:^(DSDockIconView *iconView, NSUInteger index, BOOL *stop) {
		iconView.showsLabel = self.showsLabels;
		iconView.iconSide = side;
		iconView.frame = CGRectMake(startX + (CGFloat)index * step, 0.0, step, height);
		[iconView setNeedsLayout];
	}];

	BOOL scrollable = contentWidth > width + 0.5;
	self.scrollView.contentSize = CGSizeMake(contentWidth, height);
	self.scrollView.alwaysBounceHorizontal = scrollable;
	self.scrollView.pagingEnabled = self.paging && scrollable;

	if (!self.scrollView.dragging && !self.scrollView.decelerating) {
		CGFloat maxOffsetX = MAX(0.0, contentWidth - width);
		CGPoint offset = self.scrollView.contentOffset;
		offset.y = 0.0;
		offset.x = MAX(0.0, MIN(offset.x, maxOffsetX));
		if (!CGPointEqualToPoint(offset, self.scrollView.contentOffset)) {
			self.scrollView.contentOffset = offset;
		}
	}

	[self updateFadeForScrollable:scrollable];
}

- (void)updateFadeForScrollable:(BOOL)scrollable {
	BOOL useFade = self.edgeFade && scrollable;
	if (!useFade) {
		if (self.scrollView.layer.mask) {
			self.scrollView.layer.mask = nil;
		}
		return;
	}

	self.fadeLayer.frame = self.scrollView.bounds;
	if (self.scrollView.layer.mask != self.fadeLayer) {
		self.scrollView.layer.mask = self.fadeLayer;
	}
}

@end

#pragma mark - Оверлей на SBDockView (без категории)

static const void *DSDockOverlayKey = &DSDockOverlayKey;

static DSDockOverlay *DSOverlayForDockView(SBDockView *dockView) {
	if (!dockView) {
		return nil;
	}
	return objc_getAssociatedObject(dockView, DSDockOverlayKey);
}

static void DSInstallOverlayIfNeeded(SBDockView *dockView) {
	if (!dockView || DSOverlayForDockView(dockView)) {
		return;
	}
	UIView *nativeList = DSNativeDockList(dockView);
	if (!nativeList) {
		return;
	}

	DSDockOverlay *overlay = [[DSDockOverlay alloc] initWithDockView:dockView];
	overlay.autoresizingMask = UIViewAutoresizingNone;
	objc_setAssociatedObject(dockView, DSDockOverlayKey, overlay, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
	[dockView addSubview:overlay];
	[DSDockViews() addObject:dockView];
}

static void DSReloadOverlay(SBDockView *dockView, BOOL force) {
	if (!dockView) {
		return;
	}
	if (!DSOverlayForDockView(dockView)) {
		DSInstallOverlayIfNeeded(dockView);
	}
	[DSOverlayForDockView(dockView) reloadForce:force];
}

#pragma mark - Обновление всех доков

static void DSRefreshAllDocks(BOOL force) {
	if (![NSThread isMainThread]) {
		dispatch_async(dispatch_get_main_queue(), ^{
			DSRefreshAllDocks(force);
		});
		return;
	}

	for (SBDockView *dockView in [DSDockViews() allObjects]) {
		DSReloadOverlay(dockView, force);
	}
}

// После выхода из приложения, смены ориентации и т.п. док ещё какое-то
// время «доезжает» анимацией, и кадр нативного списка бывает промежуточным.
// Повторяем раскладку с небольшой задержкой, чтобы иконки встали ровно.
static void DSScheduleDockRefresh(NSTimeInterval delay) {
	dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)),
	               dispatch_get_main_queue(), ^{
		               DSRefreshAllDocks(NO);
	               });
}

static void DSHandleForegroundTransition(void) {
	DSRefreshAllDocks(NO);
	DSScheduleDockRefresh(0.12);
	DSScheduleDockRefresh(0.5);
}

static void DSHandlePrefsChanged(CFNotificationCenterRef center, void *observer, CFStringRef name,
                                 const void *object, CFDictionaryRef userInfo) {
	dispatch_async(dispatch_get_main_queue(), ^{
		DSInvalidatePrefsCache();
		DSRefreshAllDocks(YES);
	});
}

#pragma mark - Хуки

%hook SBDockView

- (void)didMoveToWindow {
	%orig;
	if (self.window) {
		DSInstallOverlayIfNeeded(self);
		DSReloadOverlay(self, NO);
		// Док после возврата на домашний экран ещё двигается анимацией —
		// повторяем раскладку, когда всё успокоится.
		DSScheduleDockRefresh(0.1);
		DSScheduleDockRefresh(0.4);
	}
}

- (void)layoutSubviews {
	%orig;
	DSInstallOverlayIfNeeded(self);
	DSReloadOverlay(self, NO);
}

%end

%hook SBDockIconListView

- (void)layoutSubviews {
	%orig;
	DSRefreshAllDocks(NO);
}

%end

%hook SBIconController

- (void)setIsEditing:(BOOL)editing {
	%orig;
	DSRefreshAllDocks(NO);
}

- (void)setIsEditing:(BOOL)editing withFeedbackBehavior:(id)behavior {
	%orig;
	DSRefreshAllDocks(NO);
}

%end

%ctor {
	// Читаем настройки сразу, чтобы первый layout дока уже знал о них.
	DSReadPrefs();
	CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(),
	                                NULL,
	                                DSHandlePrefsChanged,
	                                (__bridge CFStringRef)DSReloadNotificationName,
	                                NULL,
	                                CFNotificationSuspensionBehaviorDeliverImmediately);

	// Возврат из приложения: док успевает переехать анимацией, поэтому
	// после активации раскладываем ещё раз с задержкой.
	[[NSNotificationCenter defaultCenter]
	    addObserverForName:UIApplicationDidBecomeActiveNotification
	                object:nil
	                 queue:[NSOperationQueue mainQueue]
	            usingBlock:^(NSNotification *note) {
		            DSHandleForegroundTransition();
	            }];
}
