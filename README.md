# QCSDKDemo — iOS приложение для умных очков

Демо-приложение для работы с умными очками через QCSDK.  
**AI-функции очков переключены на внешний бэкенд [RU_META_SERVICE](../RU_META_SERVICE/README.md)** — встроенный AI устройства не используется.

---

## Архитектура интеграции с RU_META_SERVICE

```
┌──────────────┐   BLE/QCSDK   ┌─────────────────┐   HTTP/JSON   ┌─────────────────────┐
│  Умные очки  │ ────────────► │   RUAIBridge     │ ────────────► │   RU_META_SERVICE   │
│              │               │  (перехватчик)   │               │                     │
│  • голос     │               │                  │ ◄──────────── │  POST /chat         │
│  • фото      │ ◄──────────── │  AVSpeechSynth   │    ответ      │  POST /vision       │
│  • текст     │   TTS-ответ   │  (озвучивание)   │               │  POST /web_search   │
└──────────────┘               └─────────────────┘               └─────────────────────┘
                                        │
                                        ▼
                               SFSpeechRecognizer
                               (голос → текст, STT)
```

### Поток данных

| Сценарий | Источник | Обработка | Эндпоинт |
|----------|----------|-----------|----------|
| Голосовой чат | Очки → opus → PCM | STT (Apple) → текст | `POST /chat` |
| AI-фото | Очки → JPEG/PNG | base64 | `POST /vision` |
| Текстовый запрос | Очки → текст | — | `POST /chat` |
| Поиск | Прямой вызов | — | `POST /web_search` |

---

## Новые файлы интеграции

### [`RUMetaAPIService.h`](QCSDKDemo/RUMetaAPIService.h) / [`RUMetaAPIService.m`](QCSDKDemo/RUMetaAPIService.m)

HTTP-клиент для RU_META_SERVICE. Предоставляет методы:

```objc
// Голосовой чат
[[RUMetaAPIService shared] chatWithText:@"Привет!" completion:^(RUMetaAPIResponse *r, NSError *e) { }];

// Анализ изображения
[[RUMetaAPIService shared] analyzeImageData:jpegData
                                       mode:RUVisionModeBlind
                                   question:nil
                                 completion:^(RUMetaAPIResponse *r, NSError *e) { }];

// Поиск в интернете
[[RUMetaAPIService shared] webSearchWithQuery:@"Погода в Москве" completion:^(RUMetaAPIResponse *r, NSError *e) { }];

// Health check
[[RUMetaAPIService shared] healthCheckWithCompletion:^(BOOL ok) { }];
```

**Настройка:**
```objc
[RUMetaAPIService shared].baseURL = @"http://192.168.1.100:8000"; // IP вашего сервера
[RUMetaAPIService shared].lang    = @"ru";
[RUMetaAPIService shared].timeout = 65.0;
```

---

### [`RUAIBridge.h`](QCSDKDemo/RUAIBridge.h) / [`RUAIBridge.m`](QCSDKDemo/RUAIBridge.m)

Мост между QCSDK и RU_META_SERVICE. Реализует `QCSDKManagerDelegate` и перехватывает все AI-события от очков.

**Подключение (в `viewDidLoad`):**
```objc
[RUAIBridge shared].delegate   = self;
[RUAIBridge shared].visionMode = RUVisionModeBlind; // или RUVisionModeGeneral
[[RUAIBridge shared] setupWithSDKManager:[QCSDKManager shareInstance]];
```

**Делегат `RUAIBridgeDelegate`:**
```objc
- (void)ruAIBridgeDidStartProcessing;                              // начало обработки
- (void)ruAIBridgeDidReceiveResponse:(NSString *)text mode:(NSString *)mode; // ответ
- (void)ruAIBridgeDidFailWithError:(NSString *)error;              // ошибка
- (void)ruAIBridgeDidFinishProcessing;                             // завершение
```

**Прямые вызовы:**
```objc
[[RUAIBridge shared] sendTextQuery:@"Что такое квантовый компьютер?"];
[[RUAIBridge shared] sendWebSearchQuery:@"Курс доллара сегодня"];
[[RUAIBridge shared] cancelCurrentRequest];
```

---

## Быстрый старт

### 1. Запустите RU_META_SERVICE

```bash
cd /путь/к/RU_META_SERVICE
source venv/bin/activate
uvicorn app.main:app --host 0.0.0.0 --port 8000
```

### 2. Укажите IP сервера в приложении

В [`ViewController.m`](QCSDKDemo/ViewController.m), метод `viewDidLoad`:

```objc
// Симулятор (сервер на том же Mac):
[RUMetaAPIService shared].baseURL = @"http://127.0.0.1:8000";

// Реальное устройство (сервер в локальной сети):
[RUMetaAPIService shared].baseURL = @"http://192.168.1.100:8000";
```

### 3. Добавьте разрешения в Info.plist

```xml
<!-- Микрофон (для голосового чата) -->
<key>NSMicrophoneUsageDescription</key>
<string>Используется для голосового чата с AI-ассистентом очков</string>

<!-- Распознавание речи -->
<key>NSSpeechRecognitionUsageDescription</key>
<string>Используется для преобразования голоса в текст</string>

<!-- Локальная сеть (для подключения к RU_META_SERVICE) -->
<key>NSLocalNetworkUsageDescription</key>
<string>Используется для подключения к AI-сервису в локальной сети</string>

<!-- Разрешить HTTP (если сервер без HTTPS) -->
<key>NSAppTransportSecurity</key>
<dict>
    <key>NSAllowsLocalNetworking</key>
    <true/>
    <!-- Для конкретного IP сервера: -->
    <key>NSExceptionDomains</key>
    <dict>
        <key>192.168.1.100</key>
        <dict>
            <key>NSExceptionAllowsInsecureHTTPLoads</key>
            <true/>
        </dict>
    </dict>
</dict>
```

### 4. Соберите и запустите

Откройте `QCSDKDemo.xcodeproj` в Xcode, выберите устройство/симулятор, нажмите Run.

---

## Режимы анализа изображений

| Режим | Константа | Описание |
|-------|-----------|----------|
| Для незрячих | `RUVisionModeBlind` | Описывает пространство, препятствия, людей, светофоры. Приоритет — безопасность. |
| Обычный | `RUVisionModeGeneral` | Отвечает на вопрос по картинке или кратко описывает содержимое. |

Переключение режима:
```objc
// Режим для незрячих (по умолчанию)
[RUAIBridge shared].visionMode = RUVisionModeBlind;

// Обычный режим с вопросом
[RUAIBridge shared].visionMode    = RUVisionModeGeneral;
[RUAIBridge shared].visionQuestion = @"Что написано на вывеске?";
```

---

## Что осталось без изменений

Все функции, не связанные с AI, работают как прежде:

- ✅ BLE-сканирование и подключение к очкам (`QCCentralManager`)
- ✅ Получение версии прошивки, MAC-адреса
- ✅ Управление батареей, медиафайлами
- ✅ Фото, видео, аудио запись
- ✅ Загрузка медиафайлов с очков
- ✅ OTA-обновление прошивки (BLE и WiFi)
- ✅ Конвертация opus → PCM
- ✅ Настройки голосового пробуждения
- ✅ Разбивка видеофайлов

---

## Структура проекта

```
ios_app/
├── QCSDKDemo/
│   ├── ViewController.m          # Главный экран (подключает RUAIBridge)
│   ├── RUMetaAPIService.h/.m     # ★ HTTP-клиент для RU_META_SERVICE
│   ├── RUAIBridge.h/.m           # ★ Мост QCSDK ↔ RU_META_SERVICE
│   ├── QCAIChatOpusDecoder.h/.m  # Декодер opus → PCM (без изменений)
│   ├── QCCentralManager.h/.m     # BLE Central Manager (без изменений)
│   ├── QCSDKHelper.h/.m          # Вспомогательные утилиты (без изменений)
│   └── QCScanViewController.h/.m # Экран сканирования BLE (без изменений)
├── SDK/
│   ├── QCSDK.framework           # Основной SDK очков
│   ├── JLAudioUnitKit.framework  # Аудио-кодеки (opus)
│   └── JLLogHelper.framework     # Логирование
└── README.md                     # Этот файл
```

`★` — новые файлы интеграции с RU_META_SERVICE.

---

## Диагностика

### Логи в консоли Xcode

```
[RUAIBridge] ✓ Подключён к QCSDKManager. Встроенный AI отключён, используется RU_META_SERVICE (http://...)
[RUAIBridge] ✓ RU_META_SERVICE доступен
[RUAIBridge] 🎤 Начало приёма голоса от очков
[RUAIBridge] 🗣 Распознано: Какая погода в Москве?
[RUAIBridge] → /chat: Какая погода в Москве?
[RUAIBridge] ✓ /chat ответ: Сегодня в Москве облачно, около 5 градусов.
[RUAIBridge] 🔊 TTS: Сегодня в Москве облачно, около 5 градусов.
```

### Частые проблемы

| Проблема | Причина | Решение |
|----------|---------|---------|
| `RU_META_SERVICE недоступен` | Неверный IP или сервер не запущен | Проверьте `baseURL` и запустите сервер |
| `Speech Recognition не авторизован` | Нет разрешения в Info.plist | Добавьте `NSSpeechRecognitionUsageDescription` |
| `Речь не распознана` | Тихий голос или шум | Говорите чётче, проверьте микрофон |
| HTTP-ошибка на реальном устройстве | ATS блокирует HTTP | Добавьте исключение в `NSAppTransportSecurity` |
