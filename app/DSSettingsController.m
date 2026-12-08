#import "DSSettingsController.h"

#import <spawn.h>
#import <unistd.h>
#import <math.h>

#import "../shared/DSPrefs.h"
#import "DSPickerController.h"

extern char **environ;

#pragma mark - Вспомогательные элементы

static NSString *DSVersionString(void) {
	NSString *version = [[NSBundle mainBundle] objectForInfoDictionaryKey:@"CFBundleShortVersionString"];
	return version.length > 0 ? version : @"1.0.0";
}

static BOOL DSDefaultBool(NSString *key) {
	id value = [DSDefaultPrefs() objectForKey:key];
	return [value respondsToSelector:@selector(boolValue)] ? [value boolValue] : NO;
}

static double DSDefaultDouble(NSString *key) {
	id value = [DSDefaultPrefs() objectForKey:key];
	return [value respondsToSelector:@selector(doubleValue)] ? [value doubleValue] : 0.0;
}

static void DSSpawn(NSString *path, NSArray<NSString *> *arguments) {
	const char *cPath = path.fileSystemRepresentation;
	if (!cPath || access(cPath, X_OK) != 0) {
		return;
	}

	NSMutableArray<NSString *> *argv = [NSMutableArray arrayWithObject:path];
	[argv addObjectsFromArray:arguments];

	char **cargv = calloc(argv.count + 1, sizeof(char *));
	if (!cargv) {
		return;
	}
	for (NSUInteger i = 0; i < argv.count; i++) {
		cargv[i] = (char *)argv[i].fileSystemRepresentation;
	}

	pid_t pid = 0;
	posix_spawn(&pid, cPath, NULL, NULL, cargv, environ);
	free(cargv);
}

static void DSRespring(void) {
	NSArray<NSString *> *reloadPaths = @[ @"/var/jb/usr/bin/sbreload", @"/usr/bin/sbreload" ];
	for (NSString *path in reloadPaths) {
		if (access(path.fileSystemRepresentation, X_OK) == 0) {
			DSSpawn(path, @[]);
			return;
		}
	}

	NSArray<NSString *> *killallPaths = @[ @"/var/jb/usr/bin/killall", @"/usr/bin/killall" ];
	for (NSString *path in killallPaths) {
		if (access(path.fileSystemRepresentation, X_OK) == 0) {
			DSSpawn(path, @[ @"-9", @"SpringBoard" ]);
			return;
		}
	}
}

#pragma mark - Модель строки

typedef NS_ENUM(NSInteger, DSRowKind) {
	DSRowKindSwitch = 0,
	DSRowKindSlider,
	DSRowKindValue,
	DSRowKindButton,
	DSRowKindNumber,
};

@interface DSRow : NSObject
@property (nonatomic, assign) DSRowKind kind;
@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy) NSString *key;
@property (nonatomic, copy) NSString *identifier;
@property (nonatomic, copy) NSString *detail;
@property (nonatomic, assign) double minimum;
@property (nonatomic, assign) double maximum;
@property (nonatomic, assign) BOOL integerValue;
@property (nonatomic, copy) NSString *unit;
@property (nonatomic, assign) BOOL destructive;
+ (instancetype)rowWithKind:(DSRowKind)kind title:(NSString *)title key:(NSString *)key;
@end

@implementation DSRow
+ (instancetype)rowWithKind:(DSRowKind)kind title:(NSString *)title key:(NSString *)key {
	DSRow *row = [[DSRow alloc] init];
	row.kind = kind;
	row.title = title;
	row.key = key;
	return row;
}
@end

#pragma mark - Свои контролы

@interface DSPrefSwitch : UISwitch
@property (nonatomic, copy) NSString *prefKey;
@end

@implementation DSPrefSwitch
@end

@interface DSPrefSlider : UISlider
@property (nonatomic, copy) NSString *prefKey;
@property (nonatomic, copy) NSString *unit;
@property (nonatomic, assign) BOOL integerValue;
@property (nonatomic, weak) UILabel *valueLabel;
@end

@implementation DSPrefSlider
@end

#pragma mark - Числовое поле

@interface DSNumberField : UITextField
@property (nonatomic, copy) NSString *prefKey;
@property (nonatomic, assign) NSInteger minimumValue;
@property (nonatomic, assign) NSInteger maximumValue;
@end

@implementation DSNumberField
@end

static UIToolbar *DSKeyboardToolbar(id target) {
	UIToolbar *toolbar =
	    [[UIToolbar alloc] initWithFrame:CGRectMake(0.0, 0.0, 320.0, 44.0)];
	UIBarButtonItem *flex = [[UIBarButtonItem alloc]
	    initWithBarButtonSystemItem:UIBarButtonSystemItemFlexibleSpace
	                         target:nil
	                         action:nil];
	UIBarButtonItem *done = [[UIBarButtonItem alloc] initWithTitle:@"Готово"
	                                                        style:UIBarButtonItemStyleDone
	                                                       target:target
	                                                       action:@selector(dismissKeyboard:)];
	toolbar.items = @[ flex, done ];
	[toolbar sizeToFit];
	return toolbar;
}

@interface DSSliderCell : UITableViewCell
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) UILabel *valueLabel;
@property (nonatomic, strong) DSPrefSlider *slider;
@end

@implementation DSSliderCell

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
	self = [super initWithStyle:UITableViewCellStyleDefault reuseIdentifier:reuseIdentifier];
	if (self) {
		self.selectionStyle = UITableViewCellSelectionStyleNone;

		_titleLabel = [[UILabel alloc] initWithFrame:CGRectZero];
		_titleLabel.font = [UIFont systemFontOfSize:17.0];
		_titleLabel.textColor = [UIColor labelColor];
		[self.contentView addSubview:_titleLabel];

		_valueLabel = [[UILabel alloc] initWithFrame:CGRectZero];
		_valueLabel.font = [UIFont monospacedDigitSystemFontOfSize:15.0 weight:UIFontWeightRegular];
		_valueLabel.textColor = [UIColor secondaryLabelColor];
		_valueLabel.textAlignment = NSTextAlignmentRight;
		[self.contentView addSubview:_valueLabel];

		_slider = [[DSPrefSlider alloc] initWithFrame:CGRectZero];
		_slider.continuous = YES;
		[self.contentView addSubview:_slider];
	}
	return self;
}

- (void)layoutSubviews {
	[super layoutSubviews];

	CGFloat width = self.contentView.bounds.size.width;
	CGFloat height = self.contentView.bounds.size.height;
	CGFloat valueWidth = 78.0;

	self.titleLabel.frame = CGRectMake(16.0, 8.0, width - valueWidth - 32.0, 22.0);
	self.valueLabel.frame = CGRectMake(width - valueWidth - 16.0, 8.0, valueWidth, 22.0);
	self.slider.frame = CGRectMake(16.0, 32.0, width - 32.0, 34.0);
	if (height < 66.0) {
		self.slider.frame = CGRectMake(16.0, 28.0, width - 32.0, 30.0);
	}
}

@end

#pragma mark - Контроллер настроек

@interface DSSettingsController ()
@property (nonatomic, strong) NSMutableDictionary *prefs;
@end

@implementation DSSettingsController

- (void)viewDidLoad {
	[super viewDidLoad];

	self.title = @"DockScroll";
	self.prefs = DSReadPrefs();
	self.tableView.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;
}

- (void)viewWillAppear:(BOOL)animated {
	[super viewWillAppear:animated];
	DSInvalidatePrefsCache();
	self.prefs = DSReadPrefs();
	[self.tableView reloadData];
}

#pragma mark - Секции и строки

- (NSArray<DSRow *> *)rowsForSection:(NSInteger)section {
	if (section == 0) {
		DSRow *enabled = [DSRow rowWithKind:DSRowKindSwitch
		                              title:@"Включить прокрутку дока"
		                                key:DSPrefKeyEnabled];
		DSRow *system = [DSRow rowWithKind:DSRowKindSwitch
		                             title:@"Оставлять системные приложения"
		                               key:DSPrefKeyIncludeSystemDock];
		return @[ enabled, system ];
	}

	if (section == 1) {
		NSUInteger count = [DSPrefArray(self.prefs, DSPrefKeyExtraApps) count];
		DSRow *picker = [DSRow rowWithKind:DSRowKindValue
		                            title:@"Приложения в доке"
		                              key:nil];
		picker.identifier = @"picker";
		picker.detail = [NSString stringWithFormat:@"%lu", (unsigned long)count];
		return @[ picker ];
	}

	if (section == 2) {
		DSRow *labels = [DSRow rowWithKind:DSRowKindSwitch
		                            title:@"Подписи под иконками"
		                              key:DSPrefKeyShowLabels];

		DSRow *perScreen = [DSRow rowWithKind:DSRowKindNumber
		                              title:@"Иконок на экране"
		                                key:DSPrefKeyIconsPerScreen];
		perScreen.minimum = 1.0;
		perScreen.maximum = 5000.0;
		perScreen.integerValue = YES;

		DSRow *size = [DSRow rowWithKind:DSRowKindSlider
		                          title:@"Размер иконок"
		                            key:DSPrefKeyIconSize];
		size.minimum = 36.0;
		size.maximum = 96.0;
		size.integerValue = YES;
		size.unit = @" pt";

		DSRow *fade = [DSRow rowWithKind:DSRowKindSwitch
		                          title:@"Затухание у краёв"
		                            key:DSPrefKeyEdgeFade];
		DSRow *paging = [DSRow rowWithKind:DSRowKindSwitch
		                            title:@"Постраничная прокрутка"
		                              key:DSPrefKeyPaging];
		return @[ labels, perScreen, size, fade, paging ];
	}

	if (section == 3) {
		DSRow *respring = [DSRow rowWithKind:DSRowKindButton
		                              title:@"Перезапустить SpringBoard"
		                                key:nil];
		respring.identifier = @"respring";

		DSRow *reset = [DSRow rowWithKind:DSRowKindButton
		                           title:@"Сбросить настройки"
		                             key:nil];
		reset.identifier = @"reset";
		reset.destructive = YES;
		return @[ respring, reset ];
	}

	DSRow *version = [DSRow rowWithKind:DSRowKindValue title:@"Версия" key:nil];
	version.detail = DSVersionString();

	DSRow *package = [DSRow rowWithKind:DSRowKindValue title:@"Пакет" key:nil];
	package.detail = DSPrefsDomain;

	DSRow *device = [DSRow rowWithKind:DSRowKindValue title:@"Устройство" key:nil];
	device.detail = @"iPhone 7 · iOS 15";

	return @[ version, package, device ];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
	return 5;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
	return [self rowsForSection:section].count;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
	switch (section) {
		case 0:
			return @"Док";
		case 1:
			return @"Приложения";
		case 2:
			return @"Внешний вид";
		case 3:
			return @"Действия";
		default:
			return @"О программе";
	}
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
	switch (section) {
		case 0:
			return @"Если выключить, док работает как обычный.";
		case 1:
			return @"Выбранные приложения появляются после четырёх системных. "
			        "Порядок — в порядке выбора.";
		case 2:
			return @"«Иконок на экране» — любое число от 1 до 5000. Введите число и нажмите «Готово». Изменения применяются сразу, перезапуск не нужен.";
		default:
			return nil;
	}
}

#pragma mark - Ячейки

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
	DSRow *row = [self rowsForSection:indexPath.section][indexPath.row];
	if (row.kind == DSRowKindSlider) {
		return 76.0;
	}
	return 48.0;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
	DSRow *row = [self rowsForSection:indexPath.section][indexPath.row];

	if (row.kind == DSRowKindSwitch) {
		static NSString *identifier = @"DSSwitchCell";
		UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:identifier];
		if (!cell) {
			cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:identifier];
			cell.selectionStyle = UITableViewCellSelectionStyleNone;
			DSPrefSwitch *toggle = [[DSPrefSwitch alloc] init];
			[toggle addTarget:self action:@selector(switchChanged:) forControlEvents:UIControlEventValueChanged];
			cell.accessoryView = toggle;
		}

		DSPrefSwitch *toggle = (DSPrefSwitch *)cell.accessoryView;
		toggle.prefKey = row.key;
		toggle.on = DSPrefBool(self.prefs, row.key, DSDefaultBool(row.key));
		cell.textLabel.text = row.title;
		return cell;
	}

	if (row.kind == DSRowKindSlider) {
		static NSString *identifier = @"DSSliderCell";
		DSSliderCell *cell = [tableView dequeueReusableCellWithIdentifier:identifier];
		if (!cell) {
			cell = [[DSSliderCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:identifier];
		}

		cell.titleLabel.text = row.title;
		DSPrefSlider *slider = cell.slider;
		slider.minimumValue = (float)row.minimum;
		slider.maximumValue = (float)row.maximum;
		slider.prefKey = row.key;
		slider.unit = row.unit;
		slider.integerValue = row.integerValue;
		slider.valueLabel = cell.valueLabel;

		double value = DSPrefFloat(self.prefs, row.key, DSDefaultDouble(row.key));
		value = MAX(row.minimum, MIN(row.maximum, value));
		if (row.integerValue) {
			value = round(value);
		}
		slider.value = (float)value;

		[slider removeTarget:self action:@selector(sliderChanged:) forControlEvents:UIControlEventValueChanged];
		[slider addTarget:self action:@selector(sliderChanged:) forControlEvents:UIControlEventValueChanged];
		[slider removeTarget:self
		              action:@selector(sliderFinished:)
		    forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside];
		[slider addTarget:self
		           action:@selector(sliderFinished:)
		 forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside];

		[self updateLabelForSlider:slider];
		return cell;
	}

	if (row.kind == DSRowKindNumber) {
		static NSString *identifier = @"DSNumberCell";
		UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:identifier];
		if (!cell) {
			cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault
			                               reuseIdentifier:identifier];
			cell.selectionStyle = UITableViewCellSelectionStyleNone;

			DSNumberField *field =
			    [[DSNumberField alloc] initWithFrame:CGRectMake(0.0, 0.0, 96.0, 36.0)];
			field.textAlignment = NSTextAlignmentRight;
			field.keyboardType = UIKeyboardTypeNumberPad;
			field.font = [UIFont monospacedDigitSystemFontOfSize:17.0
			                                            weight:UIFontWeightRegular];
			field.textColor = [UIColor secondaryLabelColor];
			field.inputAccessoryView = DSKeyboardToolbar(self);
			[field addTarget:self
			             action:@selector(numberFinished:)
			   forControlEvents:UIControlEventEditingDidEnd];
			cell.accessoryView = field;
		}

		DSNumberField *field = (DSNumberField *)cell.accessoryView;
		field.prefKey = row.key;
		field.minimumValue = (NSInteger)row.minimum;
		field.maximumValue = (NSInteger)row.maximum;

		NSInteger value = DSPrefInteger(self.prefs, row.key,
		                                (NSInteger)DSDefaultDouble(row.key));
		value = MAX(field.minimumValue, MIN(field.maximumValue, value));
		field.text = [NSString stringWithFormat:@"%ld", (long)value];
		cell.textLabel.text = row.title;
		return cell;
	}

	if (row.kind == DSRowKindValue) {
		static NSString *identifier = @"DSValueCell";
		UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:identifier];
		if (!cell) {
			cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:identifier];
			cell.textLabel.font = [UIFont systemFontOfSize:17.0];
			cell.detailTextLabel.textColor = [UIColor secondaryLabelColor];
		}
		cell.textLabel.text = row.title;
		cell.detailTextLabel.text = row.detail;
		cell.accessoryType = row.identifier ? UITableViewCellAccessoryDisclosureIndicator : UITableViewCellAccessoryNone;
		cell.selectionStyle = row.identifier ? UITableViewCellSelectionStyleDefault : UITableViewCellSelectionStyleNone;
		return cell;
	}

	static NSString *identifier = @"DSButtonCell";
	UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:identifier];
	if (!cell) {
		cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:identifier];
	}
	cell.textLabel.text = row.title;
	cell.textLabel.textAlignment = NSTextAlignmentCenter;
	cell.textLabel.textColor = row.destructive ? [UIColor systemRedColor] : [UIColor systemBlueColor];
	cell.accessoryType = UITableViewCellAccessoryNone;
	cell.selectionStyle = UITableViewCellSelectionStyleDefault;
	return cell;
}

#pragma mark - Действия

- (void)switchChanged:(DSPrefSwitch *)toggle {
	if (toggle.prefKey.length == 0) {
		return;
	}
	self.prefs[toggle.prefKey] = @(toggle.on);
	DSSavePrefs(self.prefs);
}

- (void)dismissKeyboard:(id)sender {
	[self.view endEditing:YES];
}

- (void)numberFinished:(DSNumberField *)field {
	if (field.prefKey.length == 0) {
		return;
	}

	NSInteger value;
	if (field.text.length == 0) {
		value = DSPrefInteger(self.prefs, field.prefKey, 4);
	} else {
		value = [field.text integerValue];
	}
	value = MAX(field.minimumValue, MIN(field.maximumValue, value));

	field.text = [NSString stringWithFormat:@"%ld", (long)value];
	self.prefs[field.prefKey] = @(value);
	DSSavePrefs(self.prefs);
}

- (void)updateLabelForSlider:(DSPrefSlider *)slider {
	double value = slider.integerValue ? round(slider.value) : slider.value;
	if (slider.integerValue) {
		slider.value = (float)value;
	}
	slider.valueLabel.text = [NSString stringWithFormat:@"%.0f%@", value, slider.unit ?: @""];
}

- (void)sliderChanged:(DSPrefSlider *)slider {
	[self updateLabelForSlider:slider];
	if (!slider.isTracking) {
		[self persistSlider:slider];
	}
}

- (void)sliderFinished:(DSPrefSlider *)slider {
	[self updateLabelForSlider:slider];
	[self persistSlider:slider];
}

- (void)persistSlider:(DSPrefSlider *)slider {
	if (slider.prefKey.length == 0) {
		return;
	}
	double value = slider.integerValue ? round(slider.value) : slider.value;
	self.prefs[slider.prefKey] = @(value);
	DSSavePrefs(self.prefs);
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
	[tableView deselectRowAtIndexPath:indexPath animated:YES];

	DSRow *row = [self rowsForSection:indexPath.section][indexPath.row];
	if (row.kind != DSRowKindValue && row.kind != DSRowKindButton) {
		return;
	}

	if ([row.identifier isEqualToString:@"picker"]) {
		DSPickerController *picker = [[DSPickerController alloc] initWithStyle:UITableViewStyleInsetGrouped];
		picker.selectedBundleIDs = DSPrefArray(self.prefs, DSPrefKeyExtraApps);
		__weak typeof(self) weakSelf = self;
		picker.selectionChanged = ^(NSArray<NSString *> *bundleIDs) {
			__strong typeof(weakSelf) strongSelf = weakSelf;
			if (!strongSelf) {
				return;
			}
			strongSelf.prefs[DSPrefKeyExtraApps] = bundleIDs ?: @[];
			DSSavePrefs(strongSelf.prefs);
			[strongSelf.tableView reloadData];
		};
		[self.navigationController pushViewController:picker animated:YES];
		return;
	}

	if ([row.identifier isEqualToString:@"respring"]) {
		UIAlertController *alert = [UIAlertController
		    alertControllerWithTitle:@"Перезапустить SpringBoard?"
		                     message:@"Экран погаснет на несколько секунд. Настройки уже сохранены."
		              preferredStyle:UIAlertControllerStyleAlert];
		[alert addAction:[UIAlertAction actionWithTitle:@"Отмена"
		                                         style:UIAlertActionStyleCancel
		                                       handler:nil]];
		[alert addAction:[UIAlertAction actionWithTitle:@"Перезапустить"
		                                         style:UIAlertActionStyleDestructive
		                                       handler:^(UIAlertAction *action) {
			                                       DSRespring();
		                                       }]];
		[self presentViewController:alert animated:YES completion:nil];
		return;
	}

	if ([row.identifier isEqualToString:@"reset"]) {
		UIAlertController *alert = [UIAlertController
		    alertControllerWithTitle:@"Сбросить настройки?"
		                     message:@"Вернутся значения по умолчанию: док включён, системные приложения на месте, дополнительные приложения убраны."
		              preferredStyle:UIAlertControllerStyleAlert];
		[alert addAction:[UIAlertAction actionWithTitle:@"Отмена"
		                                         style:UIAlertActionStyleCancel
		                                       handler:nil]];
		[alert addAction:[UIAlertAction actionWithTitle:@"Сбросить"
		                                         style:UIAlertActionStyleDestructive
		                                       handler:^(UIAlertAction *action) {
			                                       DSResetPrefs();
			                                       self.prefs = DSReadPrefs();
			                                       [self.tableView reloadData];
		                                       }]];
		[self presentViewController:alert animated:YES completion:nil];
	}
}

@end
