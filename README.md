# DockScroll

[![Build tweak](https://github.com/vaibcode-dev/DockScroll/actions/workflows/build.yml/badge.svg)](https://github.com/vaibcode-dev/DockScroll/actions/workflows/build.yml)

Прокручиваемый док для **iPhone 7 / iOS 15.x** с **rootless** джейлбрейком.

Четыре системных приложения из дока остаются на месте. Свайп влево/вправо
по доку открывает дополнительные приложения, выбранные в отдельном
приложении **DockScroll** на домашнем экране (как в FluidX, без раздела
в системных Настройках).

> Твик написан нейросетью (ИИ) в учебных целях. Автор не несёт
> ответственности за ваш iPhone и последствия установки: зависания,
> потерю данных, необходимость перепрошивки. Всё на ваш страх и риск.

## Возможности

- Горизонтальная прокрутка дока, системные 4 приложения + выбранные.
- Отдельное приложение настроек `DockScroll.app`.
- Подписи под иконками (по умолчанию выключены).
- Настройка количества иконок на «экране» дока: любое число от 1 до 5000.
- Настройка размера иконок (36–96 pt).
- Плавное затухание у краёв прокрутки.
- Постраничная прокрутка (по желанию).
- Изменения применяются сразу через Darwin-уведомление, без respring.
- В режиме редактирования домашнего экрана док возвращается к штатному
  виду, чтобы можно было пользоваться системным редактированием.

## Требования

- iPhone 7 (arm64), iOS 15.x (целевая версия 15.8.8).
- Rootless джейлбрейк (palera1n rootless / Dopamine и т.п.).
- `mobilesubstrate` или `ellekit`.

## Установка

1. Скачайте готовый `.deb` из релиза:
   <https://github.com/vaibcode-dev/DockScroll/releases/latest>
   (или соберите сами, см. ниже).
2. Установите пакет через Sileo / Zebra / `dpkg -i`.
3. После установки `postinst` зарегистрирует приложение и перезапустит
   SpringBoard.
4. На домашнем экране появится **DockScroll** — откройте его и настройте док.

Если приложение не появилось, выполните:

```sh
/var/jb/usr/bin/uicache -p /var/jb/Applications/DockScroll.app
```

## Сборка

### GitHub Actions (рекомендуется)

На Windows Theos нативно не собирается. В репозитории уже есть
`.github/workflows/build.yml`:

1. Репозиторий: <https://github.com/vaibcode-dev/DockScroll>.
2. Откройте **Actions → Build tweak → Run workflow**.
3. Готовый `.deb` будет в артефакте **DockScroll-deb**, а также в релизе
   (для ветки `main`) и в ветке `ci-logs`.

### WSL / Linux

```sh
export THEOS=$HOME/theos
make package FINALPACKAGE=1
```

Готовый пакет: `packages/com.angelss.dockscroll_<версия>_iphoneos-arm64.deb`.

Для локальной установки:

```sh
make install
```

(нужен настроенный `THEOS_DEVICE_IP` и SSH на устройство).

## Как это работает

Твик не меняет сетку `SBIconListView`. В `SBDockView` добавляется свой
`UIScrollView`:

1. Нативный `SBDockIconListView` скрывается (`hidden = YES`), но остаётся
   в иерархии — из него читаются бандлы системного дока.
2. Список приложений = системные бандлы (если включено) + выбранные
   пользователем, без дублей.
3. Поверх дока показываются кнопки с иконками, полученными через
   `+[UIImage _applicationIconImageForBundleIdentifier:format:scale:]`.
4. Запуск приложения — через `LSApplicationWorkspace` (с запасным вариантом
   через `SBIcon launchFromLocation:context:`).
5. Настройки читаются/пишутся напрямую в
   `/var/mobile/Library/Preferences/com.angelss.dockscroll.plist`.
   Приложение после сохранения рассылает Darwin-уведомление
   `com.angelss.dockscroll/ReloadPrefs`, твик перестраивает док.

### Настройки (ключи plist)

| Ключ | Тип | По умолчанию | Значение |
|---|---|---|---|
| `Enabled` | bool | `true` | Включить прокрутку |
| `IncludeSystemDock` | bool | `true` | Оставлять системные приложения |
| `ExtraApps` | array | `[]` | Bundle ID дополнительных приложений |
| `ShowLabels` | bool | `false` | Подписи под иконками |
| `IconsPerScreen` | int | `4` | Иконок на экране (1–5000) |
| `IconSize` | float | `60` | Размер иконки в pt |
| `EdgeFade` | bool | `true` | Затухание у краёв |
| `Paging` | bool | `false` | Постраничная прокрутка |

## Структура проекта

```
dockscroll/
├── Tweak.x                  # твик SpringBoard
├── DSPrefsShared.m          # обёртка над shared/DSPrefs.m для твика
├── shared/
│   ├── DSPrefs.h            # общий API настроек
│   └── DSPrefs.m
├── app/
│   ├── main.m
│   ├── DSAppDelegate.h/.m
│   ├── DSSettingsController.h/.m
│   ├── DSPickerController.h/.m
│   ├── DSPrefs.m            # обёртка над shared/DSPrefs.m
│   ├── entitlements.plist
│   ├── Makefile
│   └── Resources/
│       ├── Info.plist
│       ├── AppIcon60x60@2x.png
│       └── AppIcon60x60@3x.png
├── layout/DEBIAN/postinst
├── control
├── Makefile
├── DockScroll.plist         # фильтр SpringBoard
└── tools/make-icon.ps1      # генерация иконок приложения
```

## Ограничения и нюансы

- **Папки в доке не поддерживаются.** Показываются только приложения;
  папка из системного дока будет пропущена.
- **Перетаскивание иконок внутри нового дока недоступно.** Порядок:
  сначала системные приложения, затем выбранные — в порядке выбора.
  Чтобы изменить порядок, уберите и добавьте приложения заново.
- **Режим редактирования.** При входе в режим «тряски» оверлей
  отключается и показывается штатный док. Выйдите из редактирования —
  прокрутка вернётся.
- **Пустой список.** Если выключить системные приложения и не выбрать ни
  одного своего, останется штатный док (защита от пустого места).
- **Иконки.** Используется приватный метод UIKit; если он недоступен,
  берётся иконка из `SBIcon`. Совсем без иконки приложение не останется.
- **Совместимость с FluidX.** Твик не трогает home bar и не перехватывает
  вертикальные жесты; раскладка дока обновляется повторно после возврата из
  приложения, чтобы иконки не «съезжали» после анимации.
- **Скорость.** Иконки и названия кэшируются, а список системных приложений
  не пересобирается из-за временно пустого ответа SpringBoard.
- **Настройки не применились?** Проверьте, что plist существует:
  `/var/mobile/Library/Preferences/com.angelss.dockscroll.plist`, и что
  приложение запущено не в песочнице (для этого в `entitlements.plist`
  включены `platform-application` и `no-container`).

## Проверка на устройстве

1. Док листается влево/вправо, четыре системных приложения на месте.
2. Иконки из выбранных приложений запускают эти приложения.
3. Изменения в приложении **DockScroll** применяются сразу, без respring.
4. В режиме редактирования (тряска) виден штатный док.

Если что-то не работает, снимите лог SpringBoard:

```sh
log stream --predicate 'process == "SpringBoard"' --level debug
```

и пришлите строки с `DockScroll`.

## Удаление

```sh
/var/jb/usr/bin/dpkg -r com.angelss.dockscroll
```

После удаления выполните respring. Настройки в
`/var/mobile/Library/Preferences/com.angelss.dockscroll.plist` можно удалить
вручную.

## Лицензия

Учебный проект. Используйте на свой страх и риск.
