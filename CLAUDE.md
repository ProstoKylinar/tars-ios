# ios_app — TARS Companion App (Smart Glasses)

## Что это
iOS-приложение-компаньон для смарт-очков TARS. Является мостом:
очки ↔ Bluetooth (QCSDK) ↔ iOS ↔ HTTPS ↔ gateway-backend.

## Стек
- **Язык**: Objective-C (не менять на Swift без явного указания)
- **SDK очков**: QCSDK (проприетарный BLE SDK, папка SDK/ — только читать)
- **Speech**: SFSpeechRecognizer (on-device, offline) — hotword "ТАРС" + query STT
- **TTS**: AVSpeechSynthesizer — синтез ответа, маршрутизируется через Bluetooth на очки
- **HTTP**: NSURLSession — запросы к gateway-backend с JWT

## Ключевые факты о железе
- **STT делает iPhone mic** — SFSpeechRecognizer слушает hotword и записывает запрос.
  Аудио с mic очков (Opus по BLE) игнорируется — iPhone mic надёжнее.
- **TTS делает iPhone** — AVSpeechSynthesizer → Bluetooth audio → очки
- **Камера очков** → чанки JPEG по BLE → iOS собирает → base64 → сервер → TTS
- **Hotword "ТАРС"** — on-device SFSpeechRecognizer, офлайн

## Полный пайплайн (голосовой чат)
```
iPhone mic → SFSpeechRecognizer (hotword mode, on-device)
    → "ТАРС" обнаружен → AudioServicesPlaySystemSound(1057) [бип "говорите"]
    → 0.9с задержка (хвост слова "ТАРС" затихает)
    → startListeningForQuery (iPhone mic записывает запрос, server-based STT)
    → query transcribed → AudioServicesPlaySystemSound(1054) [бип "запись окончена"]
    → stopListening [mic ВЫКЛЮЧЕН — не мешает TTS!]
    → POST /api/v1/chat {"text": "...", "mode": "chat"}
    → ответ сервера → stopListening + speakText:
    → ttsServiceDidFinishSpeaking → startListening [hotword снова активен]
```

## Полный пайплайн (Vision — DoubleTap)
```
DoubleTap (blind mode):
    takeAIImageWithSharpnessLevel → чанки JPEG → _sendPendingVisionRequest
    → POST /api/v1/vision {"image": base64, "mode": "blind"}
    → TTS описание сцены

DoubleTap (general mode):
    AudioServicesPlaySystemSound(1057) + startListeningForQuery [ПАРАЛЛЕЛЬНО с фото]
    takeAIImageWithSharpnessLevel → чанки JPEG
    queryTranscribed → pendingVisionQuestion сохранён
    Когда оба готовы → _sendPendingVisionRequest
    → POST /api/v1/vision {"image": base64, "mode": "general", "question": "текст"}
    → TTS ответ на вопрос
```

## КРИТИЧНО: Mic и TTS никогда не работают одновременно
AVAudioEngine (mic) и AVSpeechSynthesizer (TTS) конкурируют за AVAudioSession.
Запуск mic во время TTS прерывает воспроизведение на середине.

**Правило**: перед каждым `speakText:` вызывать `stopListening`.
Mic возобновляется только в `ttsServiceDidFinishSpeaking` / `ttsServiceDidStopSpeaking`.

Прерывание ответа голосом ("хватит") НЕ поддерживается — только жест ← (Backward tap).

## Звуковые сигналы
| Событие | Звук |
|---------|------|
| Hotword "ТАРС" услышан | `AudioServicesPlaySystemSound(1057)` |
| Запись запроса окончена | `AudioServicesPlaySystemSound(1054)` |
| Vision general: говорите вопрос | `AudioServicesPlaySystemSound(1057)` |

## Маппинг жестов → действия

| Жест | Действие |
|------|----------|
| SingleTap | Голосовой AI-чат (mode=chat) |
| DoubleTap | Фото + Vision (blind: сразу; general: фото + голосовой вопрос параллельно) |
| TripleTap | Режим перевода речи |
| LongPress | Голосовой поиск (mode=web_search) |
| Backward | Прервать текущую операцию |
| Wear | Подключение: проверить сервер, запустить hotword |
| Remove | Снял очки: остановить hotword + TTS |

## Архитектура TARSHotwordDetector

### Три публичных метода
- `startListening` — hotword "ТАРС" (on-device, все буквы: тарс/tars/тар/tarс)
- `startListeningForQuery` — записывает запрос (свежий SFSpeechRecognizer, server-based)
- `stopListening` — выключает mic полностью (идемпотентен)

`startListeningForCancelWord` существует, но НЕ вызывается во время TTS.

### Важные детали реализации
- Каждый `start*` делает полный restart AVAudioEngine (stop + new engine).
  Переиспользование работающего engine даёт "молчащий" recognizer — баг iOS.
- Флаги режима (isInQueryMode и т.п.) устанавливаются ПОСЛЕ stopListening,
  т.к. stopListening их сбрасывает.
- `activeQueryRecognizer` держит strong ссылку на query-recognizer:
  SFSpeechRecognitionTask не удерживает recognizer на iOS 17+ — без этого task молчит.

## Структура проекта
```
ios_app/
├── SmartGlasses/
│   ├── AppDelegate.h / .m
│   ├── SceneDelegate.h / .m
│   ├── Services/
│   │   ├── BluetoothManager.h/.m       # CBCentralManager + QCSDK
│   │   ├── GatewayService.h/.m         # HTTP к backend (NSURLSession + JWT)
│   │   ├── GlassesSDKWrapper.h/.m      # Главный координатор: жесты → пайплайн
│   │   ├── TTSService.h/.m             # AVSpeechSynthesizer → Bluetooth
│   │   └── TARSHotwordDetector.h/.m    # SFSpeechRecognizer (hotword + query)
│   ├── ViewControllers/
│   │   ├── MainViewController.h/.m     # UI: статус BT + сервера (только отображение)
│   │   └── SettingsViewController.h/.m # URL сервера, язык TTS, режим vision
│   └── Models/
│       ├── GlassesCommand.h/.m
│       └── GatewayResponse.h/.m
├── QCSDKDemo/              # ТОЛЬКО ЧИТАТЬ
├── QCSDKDemo.xcodeproj/    # ТОЛЬКО ЧИТАТЬ
├── SDK/                    # ТОЛЬКО ЧИТАТЬ
└── README.md
```

## GatewayService — HTTP API

```objc
// Чат
- (void)sendChatText:(NSString *)text mode:(NSString *)mode
          completion:(void(^)(NSString *answer, NSError *error))completion;

// Vision без вопроса
- (void)sendVisionImage:(NSData *)imageJPEG mode:(NSString *)mode
             completion:(void(^)(NSString *description, NSError *error))completion;

// Vision с голосовым вопросом (general mode)
- (void)sendVisionImage:(NSData *)imageJPEG mode:(NSString *)mode
               question:(nullable NSString *)question
             completion:(void(^)(NSString *description, NSError *error))completion;

// Перевод
- (void)translateText:(NSString *)text fromLang:(NSString *)fromLang toLang:(NSString *)toLang
           completion:(void(^)(NSString *translation, NSError *error))completion;
```

## Правила
- **Язык**: Objective-C
- Комментарии на русском языке
- Вся бизнес-логика — в Services/, ViewControllers — только UI
- **Mic НИКОГДА не включать во время TTS** (критично, см. выше)
- URL и токены — Info.plist / NSUserDefaults, не хардкодить
- Перед изменением файла — прочитать его полностью
- Не трогать: QCSDKDemo/, QCSDKDemo.xcodeproj/, SDK/
