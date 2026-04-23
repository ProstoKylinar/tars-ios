# ios_app — TARS Companion App (Smart Glasses)

## Что это
iOS-приложение-компаньон для смарт-очков TARS. Является мостом:
очки ↔ Bluetooth ↔ iOS ↔ HTTPS ↔ backend.

## Ключевые факты о железе
- **STT делает iPhone** — очки записывают звук с mic и передают Opus-аудио по BLE (40 байт/20ms, 16kHz), iOS декодирует через JLOpusDecoder и распознаёт через SFSpeechRecognizer
- **TTS делает iOS** — текст → PCM → очки через JLAudioUnitKit (16kHz, mono, Opus/PCM)
- **Hotword "ТАРС"** — обнаруживается на iPhone через SFSpeechRecognizer (on-device, offline)
- Камера очков → чанки JPEG через BT → iOS → base64 → сервер → описание → TTS

## Hotword "ТАРС" — архитектура

### Почему не через SDK очков
`setVoiceWakeup:YES` включает wakeup очков, но слово зашито в прошивке производителя
(не "ТАРС"). Менять прошивку нельзя. Поэтому hotword детектируется на iPhone.

### Реализация: SFSpeechRecognizer (on-device)
```
Постоянно слушает iPhone mic (фоновый режим)
    ↓
SFSpeechRecognizer с recognitionTask (locale: ru-RU или en-US)
    ↓
Когда в тексте есть "ТАРС" / "TARS" / "TАRС" (fuzzy)
    ↓
[TARSHotwordDetector] уведомляет GlassesSDKWrapper
    ↓
Очки → QCOperatorDeviceModeSpeechRecognition → пользователь говорит запрос
    ↓
didReceiveAIChatTextMessage: → обработка
```

### Технические детали hotword
- `SFSpeechRecognizer` с `SFSpeechAudioBufferRecognitionRequest`
- `requiresOnDeviceRecognition = YES` — работает без интернета, не гоняет аудио в Apple
- Сессия `AVAudioSession` в режиме `.record` + background mode "audio"
- При обнаружении слова воспроизвести звуковой сигнал (короткий "дзинь") через `AudioServicesPlaySystemSound`
- После активации — выключить hotword детектор на время запроса (чтобы не мешал)
- После окончания ответа — снова включить

### Класс TARSHotwordDetector
```objc
// TARSHotwordDetector.h
@protocol TARSHotwordDetectorDelegate <NSObject>
- (void)hotwordDetected; // вызывается когда услышали "ТАРС"
@end

@interface TARSHotwordDetector : NSObject
@property (nonatomic, weak) id<TARSHotwordDetectorDelegate> delegate;
- (void)startListening;
- (void)stopListening;
@property (nonatomic, readonly) BOOL isListening;
@end
```

## Маппинг жестов → действия

| Жест (QCDeviceTouchAction) | Действие |
|---------------------------|----------|
| `QCDeviceTouchActionSingleTap` (0x06) | Голосовой чат (SpeechRecognition mode) |
| `QCDeviceTouchActionDoubleTap` (0x07) | Сфотографировать + Vision (blind mode) |
| `QCDeviceTouchActionTripleTap` (0x08) | Режим перевода (TranslateStart) |
| `QCDeviceTouchActionLongPress` (0x05) | Голосовой поиск (web_search mode) |
| `QCDeviceTouchActionForward` (0x03) | Повторить последний ответ TTS |
| `QCDeviceTouchActionBackward` (0x04) | Стоп / отмена (stopAIChat + stopSpeaking) |
| `QCDeviceTouchActionWear` (0x01) | Подключение: проверить статус сервера, начать TARSHotwordDetector |
| `QCDeviceTouchActionRemove` (0x02) | Снял очки: пауза всех активных запросов, остановить hotword |

## Реальный поток для каждого режима

### Голосовой чат (SingleTap или hotword "ТАРС")
```
[iOS] setAISpeekModel: ThinkingStart (очки показывают "думаю")
[iOS] setDeviceMode: SpeechRecognition → очки начинают STT
[Очки→iOS] didReceiveAIChatTextMessage:(text)
[iOS] POST /api/v1/chat {"text": text, "mode": "chat"}
[Сервер→iOS] {"ok": true, "text": "Ответ без markdown..."}
[iOS] setAISpeekModel: Start (очки показывают "говорю")
[iOS] TTSService speakText: → JLAudioUnitPlayer PCM поток → очки
[iOS] setAISpeekModel: Stop
[iOS] снова startListening в TARSHotwordDetector
```

### Vision / Камера (DoubleTap)
```
[iOS] takeAIImageWithSharpnessLevel: QGAIImageSharpnessLevel3
[Очки→iOS] didReceiveAIChatImageDataChunkAtIndex:totalCount:data: (накапливать в NSMutableData)
[iOS] когда index == totalCount-1 → POST /api/v1/vision {"image": base64, "mode": "blind"}
[Сервер→iOS] {"ok": true, "text": "Перед вами..."}
[iOS] TTSService speakText:
```

### Перевод (TripleTap)
```
[iOS] setDeviceMode: TranslateStart
[Очки→iOS] didReceiveAIChatTextMessage:(originalText)
[iOS] определить язык оригинала (NSLinguisticTagger или спросить пользователя в настройках)
[iOS] POST /api/v1/translate {"text": originalText, "from_lang": "auto", "to_lang": "ru"}
[Сервер→iOS] {"ok": true, "text": "перевод..."}
[iOS] TTSService speakText:
[iOS] setDeviceMode: TranslateStop
```

### Веб-поиск (LongPress)
```
Аналогично чату, но POST /api/v1/chat с mode="web_search"
```

## TTS на очках — как это работает

### Схема
```
NSString (ответ сервера)
    ↓ AVSpeechSynthesizer (синтезирует голос в PCM буфер)
    ↓ AVAudioPCMBuffer → NSData (16kHz, 16-bit, mono)
    ↓ JLAudioUnitPlayer initWithPCMFormat: + appendPCMData:
    ↓ Очки воспроизводят
```

### TTSService — ключевые детали
```objc
// Формат для JLAudioUnitPlayer (должен совпадать с JLOpusFormat.defaultFormats)
AudioStreamBasicDescription format = {
    .mSampleRate       = 16000,
    .mFormatID         = kAudioFormatLinearPCM,
    .mFormatFlags      = kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked,
    .mBitsPerChannel   = 16,
    .mChannelsPerFrame = 1,
    .mBytesPerFrame    = 2,
    .mFramesPerPacket  = 1,
    .mBytesPerPacket   = 2,
};

// Синтез через AVSpeechSynthesizer с записью PCM
// Затем appendPCMData: в JLAudioUnitPlayer (PCM streaming mode)
```

## Структура проекта
```
ios_app/
├── SmartGlasses/
│   ├── AppDelegate.h / .m
│   ├── SceneDelegate.h / .m
│   ├── Services/
│   │   ├── BluetoothManager.h/.m       # CBCentralManager + QCSDK подключение
│   │   ├── GatewayService.h/.m         # HTTP к backend (URLSession + JWT)
│   │   ├── GlassesSDKWrapper.h/.m      # QCSDKManagerDelegate, маппинг жестов
│   │   ├── TTSService.h/.m             # AVSpeechSynthesizer → JLAudioUnitPlayer
│   │   └── TARSHotwordDetector.h/.m    # SFSpeechRecognizer, on-device "ТАРС"
│   ├── ViewControllers/
│   │   ├── MainViewController.h/.m     # UI: статус BT + сервера, только отображение
│   │   └── SettingsViewController.h/.m # URL сервера, язык TTS, язык перевода
│   └── Models/
│       ├── GlassesCommand.h/.m         # QCDeviceTouchAction → строки/действия
│       └── GatewayResponse.h/.m        # парсинг ApiResponse JSON
├── QCSDKDemo/              # ТОЛЬКО ЧИТАТЬ
├── QCSDKDemo.xcodeproj/    # ТОЛЬКО ЧИТАТЬ
├── SDK/                    # ТОЛЬКО ЧИТАТЬ
└── README.md
```

## GatewayService — HTTP к серверу

```objc
@interface GatewayService : NSObject

// Аутентификация по MAC-адресу очков
- (void)authenticateDeviceId:(NSString *)deviceId
                  completion:(void(^)(NSString *token, NSError *error))completion;

// Проверка сервера (при подключении очков)
- (void)getStatusWithCompletion:(void(^)(BOOL ok, NSString *version))completion;

// AI чат — mode: "chat" или "web_search"
- (void)sendChatText:(NSString *)text
                mode:(NSString *)mode
            language:(NSString *)lang
          completion:(void(^)(NSString *answer, NSError *error))completion;

// Анализ изображения — mode: "blind" или "general"
- (void)sendVisionImage:(NSData *)imageJPEG
                   mode:(NSString *)mode
             completion:(void(^)(NSString *description, NSError *error))completion;

// Перевод текста
- (void)translateText:(NSString *)text
             fromLang:(NSString *)fromLang
               toLang:(NSString *)toLang
           completion:(void(^)(NSString *translation, NSError *error))completion;
@end
```

### Авторизация
- JWT-токен хранится в `NSUserDefaults` + Keychain (по device_id)
- Передаётся как `Authorization: Bearer <token>` во всех запросах кроме `/auth/token`
- При 401 — повторно запрашивает токен и ретраит

## Info.plist ключи
```xml
<key>GatewayBaseURL</key>       → http://localhost:8000 (dev)
<key>TARSDefaultLanguage</key>  → ru
<key>TARSTranslateTo</key>      → ru
```

## Разрешения (NSUsageDescription в Info.plist)
```
NSMicrophoneUsageDescription → "ТАРС использует микрофон для распознавания голоса"
NSSpeechRecognitionUsageDescription → "ТАРС слушает команду активации"
NSBluetoothAlwaysUsageDescription   → "ТАРС подключается к очкам по Bluetooth"
```

## Правила
- **Язык**: Objective-C (не менять на Swift без явного указания)
- Комментарии на русском языке
- Вся логика SDK — только через GlassesSDKWrapper
- ViewControllers — только UI
- TARSHotwordDetector выключается на время запроса, включается после ответа
- URL и токены — только через Info.plist / Keychain, не хардкодить
- Перед изменением существующего файла — прочитай его полностью
- Не трогать: QCSDKDemo/, QCSDKDemo.xcodeproj/, SDK/

## Что НЕ делает iOS-приложение
- **Не отправляет аудио** на сервер (очки делают STT)
- **Не обрабатывает markdown** в ответах (сервер возвращает чистый текст)
- Не содержит бизнес-логику в ViewControllers
