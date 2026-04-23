# TARS — iOS-компаньон для смарт-очков

iOS-приложение, которое соединяет смарт-очки A2 с AI-бэкендом TARS. Очки — это «железо»: камера, микрофон, дисплей, BLE-чип. Вся логика живёт здесь и на сервере.

---

## Как это работает

```
┌──────────────┐  BLE (QCSDK)   ┌──────────────────┐  HTTPS  ┌──────────────────┐
│  Очки A2     │ ◄────────────► │   iPhone (TARS)  │ ───────► │  gateway-backend │
│              │                │                  │ ◄─────── │                  │
│  mic → Opus  │ ──────────────►│  JLOpusDecoder   │          │  /api/v1/chat    │
│  camera→JPEG │ ──────────────►│  STT / Vision    │          │  /api/v1/vision  │
│  touch events│ ──────────────►│  GlassesSDKWrapper│         │  /api/v1/translate│
│  TTS ← PCM   │ ◄──────────────│  TTSService      │          │  /api/v1/status  │
└──────────────┘                └──────────────────┘          └──────────────────┘
```

### Полный пайплайн голосового запроса

```
1. iPhone mic постоянно слушает (SFSpeechRecognizer, on-device, offline)
2. Услышали "ТАРС" → TARSHotwordDetector уведомляет GlassesSDKWrapper
3. setDeviceMode: SpeechRecognition → очки включают свой микрофон
4. Очки пишут голос и шлют Opus-аудио по BLE (40 байт / 20 мс, 16kHz mono)
5. JLOpusDecoder декодирует чанки → накапливается PCM-буфер
6. didFinishReceivingAIChatVoiceData → SFSpeechRecognizer (ru-RU) → текст запроса
7. POST /api/v1/chat {"text": "...", "mode": "chat"} → сервер возвращает текст
8. AVSpeechSynthesizer синтезирует PCM → воспроизводится через очки
9. Детектор "ТАРС" снова активируется, ждём следующую команду
```

---

## Жесты на очках

| Жест | Действие |
|------|----------|
| Одиночный тап | Голосовой AI-чат |
| Двойной тап | Сфотографировать + описать (Vision) |
| Тройной тап | Режим перевода речи |
| Долгое нажатие | Голосовой веб-поиск |
| Слайд вперёд | Повторить последний ответ |
| Слайд назад | Стоп / прервать |
| Надел очки | Проверить сервер, запустить детектор |
| Снял очки | Пауза всех операций |

Голосовая команда **"ТАРС"** (с iPhone mic) делает то же что одиночный тап.  
Голосовая команда **"хватит"** во время ответа — прерывает его.

---

## Архитектура кода

```
SmartGlasses/
├── AppDelegate.m              — инициализация синглтонов (порядок важен)
├── SceneDelegate.m            — создание окна, DI в MainViewController
│
├── Services/
│   ├── BluetoothManager       — BLE-сканирование и подключение (CBCentralManager)
│   │                            фильтр: только устройства с именем "a2..."
│   │                            после подключения регистрирует периферию в QCSDKManager
│   │
│   ├── GlassesSDKWrapper      — центральный координатор, QCSDKManagerDelegate
│   │                            • маппинг жестов → действия
│   │                            • получает Opus-аудио с очков, декодирует, делает STT
│   │                            • собирает JPEG-чанки от камеры
│   │                            • управляет isBusy-флагом (не принимает команды пока занят)
│   │
│   ├── GatewayService         — HTTP-клиент (URLSession + JWT Bearer)
│   │                            • /api/v1/chat, /vision, /translate, /status, /auth/token
│   │                            • токен получается по MAC-адресу очков при подключении
│   │
│   ├── TTSService             — текст → речь через AVSpeechSynthesizer
│   │                            • сигнализирует очкам setAISpeekModel: Start/Stop
│   │
│   └── TARSHotwordDetector    — постоянно слушает iPhone mic
│                                • SFSpeechRecognizer, on-device, ru-RU
│                                • fuzzy-поиск "ТАРС"/"TARS" в распознанном тексте
│                                • выключается на время запроса, включается после ответа
│
├── ViewControllers/
│   ├── MainViewController     — только UI: статус очков, сервера, батарея, режим
│   └── SettingsViewController — URL сервера, язык TTS, язык перевода, режим камеры
│
└── Models/
    ├── GlassesCommand         — QCDeviceTouchAction → строки/описания
    └── GatewayResponse        — парсинг JSON-ответов бэкенда
```

---

## Ключевые технические детали

### BLE-инициализация (порядок обязателен)

```
CBCentralManager.connect(peripheral)
    ↓
QCSDKManager.addPeripheral:finished:   — SDK регистрирует периферию, открывает GATT
    ↓
OdmNotifyRetrieveFinish               — все BLE-характеристики обнаружены, ТОЛЬКО ТЕПЕРЬ можно слать команды
    ↓
setupDeviceDateTime → getDeviceMacAddress → authenticateDeviceId   — последовательно, не параллельно
```

Если слать команды до `OdmNotifyRetrieveFinish` — они падают с ошибкой "peripheral busy".

### Голосовой пайплайн (очки → STT)

Очки не делают STT сами. Они отдают сырой Opus (16kHz, mono, 40 байт/фрейм).

```objc
// 1. Приходит Opus-чанк
- (void)didReceiveAIChatVoiceOpusData:(NSData *)opusData {
    [self.opusDecoder opusDecoderInputData:opusData]; // JLOpusDecoder
}

// 2. JLOpusDecoderDelegate пишет PCM в буфер
- (void)opusDecoder:(JLOpusDecoder *)d Data:(NSData *)pcm error:(NSError *)e {
    [self.voicePCMBuffer appendData:pcm];
}

// 3. Конец записи → STT
- (void)didFinishReceivingAIChatVoiceData {
    // Int16 PCM → Float32 → AVAudioPCMBuffer → SFSpeechRecognizer
}
```

### Vision (камера)

Очки шлют JPEG по частям:

```objc
- (void)didReceiveAIChatImageDataChunkAtIndex:(NSInteger)index
                                   totalCount:(NSInteger)totalCount
                                         data:(NSData *)data {
    [self.imageBuffer appendData:data];
    if (index == totalCount - 1) {
        // Весь JPEG собран — POST /api/v1/vision
    }
}
```

### Два режима камеры

- `blind` — подробное описание пространства, препятствий, людей (для незрячих)
- `general` — краткое описание или ответ на вопрос по содержимому кадра

Режим переключается в настройках, хранится в NSUserDefaults.

---

## Быстрый старт

### Требования

- Xcode 15+, iOS 15+, iPhone с Bluetooth
- Очки A2 (имя начинается с "a2")
- Запущенный [gateway-backend](../gateway-backend/README.md)

### Сборка

1. Открыть `QCSDKDemo.xcodeproj` в Xcode
2. Выбрать своё устройство (симулятор не поддерживает BLE)
3. В настройках приложения указать URL сервера (по умолчанию `https://api.tars-tech.ru`)
4. Доверять сертификату разработчика: Settings → General → VPN & Device Management
5. Run

### Первое подключение

1. Включить очки
2. Открыть приложение → нажать "Подключить очки"
3. Приложение найдёт устройство `A2_xxxx` и подключится автоматически
4. В консоли должны появиться:
   ```
   [GlassesSDKWrapper] BLE-характеристики готовы — инициализируем очки
   [GlassesSDKWrapper] Время: синхронизировано
   [GlassesSDKWrapper] Авторизация успешна
   [TARSHotword] Начал слушать (hotword ТАРС)
   ```
5. Сказать "ТАРС" в микрофон iPhone → очки начнут запись

---

## Диагностика

| Симптом | Причина | Решение |
|---------|---------|---------|
| Подключается не к тем устройствам | BLE сканирует всё подряд | Проверить фильтр `[name hasPrefix:@"a2"]` в BluetoothManager |
| Команды к очкам падают сразу после подключения | Отправка до `OdmNotifyRetrieveFinish` | Проверить логику в `setupSDK` |
| Детектор ТАРС срабатывает один раз | `isBusy` остался `YES` | Проверить что `cancelCurrentOperation` / `ttsServiceDidFinishSpeaking` вызываются |
| STT возвращает пустой результат | Мало аудио или тишина | Проверить `voicePCMBuffer.length` в логах |
| Сервер недоступен | Неверный URL или сервер не запущен | Нажать "Проверить сервер" на главном экране |
| Vision не работает | Очки не прислали JPEG | Проверить `didReceiveAIChatImageDataChunkAtIndex:` в логах |

### Ключевые логи

```
[TARSBluetoothManager] Обнаружено устройство: A2_xxxx   — очки найдены
[GlassesSDKWrapper] BLE-характеристики готовы            — можно слать команды
[GlassesSDKWrapper] Авторизация успешна                  — JWT получен
[TARSHotword] Hotword обнаружен в: 'старс'               — ТАРС услышан
[GlassesSDKWrapper] Приём голоса с очков...              — Opus-аудио поступает
[GlassesSDKWrapper] Голос получен: XXXX байт PCM         — запись закончена
[GlassesSDKWrapper] STT результат: 'текст запроса'       — распознано
[GatewayService] Ответ получен                           — сервер ответил
[TTSService] Озвучиваю: ...                              — начинаем TTS
```
