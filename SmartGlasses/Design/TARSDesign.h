//
//  TARSDesign.h
//  SmartGlasses
//
//  Единый дизайн-токен TARS: цвета, шрифты, константы.
//  Референсы: Palantir Gotham, Anduril, Linear.
//

#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

// ─── Фон ────────────────────────────────────────────────────────────────────
// #0F0F12 — почти чёрный с холодным подтоном (как у Palantir)
#define TARS_BG         [UIColor colorWithRed:0.059f green:0.059f blue:0.071f alpha:1.f]
// #19191F — surface поверх фона (карточки, секции)
#define TARS_SURFACE    [UIColor colorWithRed:0.098f green:0.098f blue:0.122f alpha:1.f]
// #25252F — приподнятая поверхность (кнопки, chips)
#define TARS_RAISED     [UIColor colorWithRed:0.145f green:0.145f blue:0.184f alpha:1.f]
// #2E2E3A — граница (0.5pt)
#define TARS_BORDER     [UIColor colorWithRed:0.180f green:0.180f blue:0.227f alpha:1.f]

// ─── Текст ───────────────────────────────────────────────────────────────────
// #F0F0F2 — основной текст
#define TARS_TEXT       [UIColor colorWithWhite:0.941f alpha:1.f]
// #7A7A8A — вторичный текст (лейблы, метаданные)
#define TARS_TEXT_DIM   [UIColor colorWithRed:0.478f green:0.478f blue:0.541f alpha:1.f]
// #3E3E4E — заглушённый текст (disabled)
#define TARS_TEXT_MUTED [UIColor colorWithRed:0.243f green:0.243f blue:0.306f alpha:1.f]

// ─── Акцент (один, холодный синий — Palantir style) ──────────────────────────
// #3D8EFF
#define TARS_ACCENT     [UIColor colorWithRed:0.239f green:0.557f blue:1.000f alpha:1.f]
// Accent с прозрачностью — для glow, подсветки карточки
#define TARS_ACCENT_DIM [UIColor colorWithRed:0.239f green:0.557f blue:1.000f alpha:0.12f]
#define TARS_ACCENT_MID [UIColor colorWithRed:0.239f green:0.557f blue:1.000f alpha:0.25f]

// ─── Статусы ──────────────────────────────────────────────────────────────────
// #29C76F — зелёный (подключено, ОК)
#define TARS_OK         [UIColor colorWithRed:0.161f green:0.780f blue:0.435f alpha:1.f]
#define TARS_OK_DIM     [UIColor colorWithRed:0.161f green:0.780f blue:0.435f alpha:0.15f]
// #F5A623 — жёлтый (предупреждение, поиск)
#define TARS_WARN       [UIColor colorWithRed:0.961f green:0.651f blue:0.137f alpha:1.f]
// #FF4D4D — красный (ошибка, отключено)
#define TARS_ERR        [UIColor colorWithRed:1.000f green:0.302f blue:0.302f alpha:1.f]
#define TARS_ERR_DIM    [UIColor colorWithRed:1.000f green:0.302f blue:0.302f alpha:0.12f]

// ─── Типографика ──────────────────────────────────────────────────────────────
// Hero: заголовок онбординга
#define TARS_FONT_HERO      [UIFont systemFontOfSize:28.f weight:UIFontWeightBold]
// Title: название экрана, имя в nav bar
#define TARS_FONT_TITLE     [UIFont systemFontOfSize:17.f weight:UIFontWeightSemibold]
// Headline: заголовок карточки
#define TARS_FONT_HEADLINE  [UIFont systemFontOfSize:13.f weight:UIFontWeightSemibold]
// Body: основной текст
#define TARS_FONT_BODY      [UIFont systemFontOfSize:15.f weight:UIFontWeightRegular]
// Caption: лейблы, подписи
#define TARS_FONT_CAPTION   [UIFont systemFontOfSize:12.f weight:UIFontWeightMedium]
// Label CAPS: section headers (как Palantir sidebar labels)
#define TARS_FONT_LABEL     [UIFont systemFontOfSize:10.f weight:UIFontWeightSemibold]
// Mono: данные (батарея %, latency ms, версия)
#define TARS_FONT_MONO      [UIFont monospacedSystemFontOfSize:12.f weight:UIFontWeightRegular]
#define TARS_FONT_MONO_SM   [UIFont monospacedSystemFontOfSize:11.f weight:UIFontWeightRegular]
// Mono CAPS: HUD-лейблы секций (TELEMETRY / DEVICE / LINK)
#define TARS_FONT_MONO_CAPS [UIFont monospacedSystemFontOfSize:10.f weight:UIFontWeightSemibold]
// Mono LG: command-чипы (CHAT / VIEW / NET / TRNS)
#define TARS_FONT_MONO_LG   [UIFont monospacedSystemFontOfSize:11.f weight:UIFontWeightSemibold]
// Primary button label: широкий трекинг
#define TARS_FONT_PRIMARY   [UIFont systemFontOfSize:13.f weight:UIFontWeightSemibold]

// ─── Геометрия ────────────────────────────────────────────────────────────────
#define TARS_RADIUS_SM  6.f
#define TARS_RADIUS     12.f
#define TARS_RADIUS_LG  16.f
#define TARS_MARGIN     20.f
#define TARS_GAP_SM     6.f
#define TARS_GAP        12.f
#define TARS_GAP_LG     20.f
#define TARS_BORDER_W   0.5f
#define TARS_HUD_LINE_W 1.f

// ─── NSUserDefaults ключи ─────────────────────────────────────────────────────
static NSString *const kTARSOnboardingDoneKey = @"TARSOnboardingDone";

NS_ASSUME_NONNULL_END
