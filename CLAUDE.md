# ios_app — Smart Glasses Companion App

## Проект
iOS-приложение-компаньон для смарт-очков. Очки сами по себе не имеют интернета —
они соединяются с телефоном по Bluetooth, телефон передаёт данные на gateway-backend.

## Архитектура потока данных
```
Очки (BT) → iOS App → gateway-backend (HTTPS) → ответ → iOS App → Очки (BT)
```

## Стек
- Язык: Objective-C (нативный, не менять на Swift без явного указания)
- SDK очков: локально в папке `../SDK for glasses/` — читай документацию оттуда
- Минимальная версия iOS: 15.0
- Bluetooth: CoreBluetooth framework
- Сеть: URLSession (без сторонних библиотек если не нужно)

## Возможности очков (из SDK)
- **Аудио**: воспроизведение музыки, звонки, open-ear динамики
- **Микрофон**: запись голоса, передача аудиопотока
- **Камера**: фото и видео, передача кадров
- **AI-распознавание**: встроенная обработка изображений на стороне очков
- **Touch**: жесты на дужке (tap, swipe, hold)

## Структура проекта (создать если нет)
```
ios_app/
├── SmartGlasses/
│   ├── AppDelegate.m
│   ├── SceneDelegate.m
│   ├── Services/
│   │   ├── BluetoothManager.m   # соединение с очками
│   │   ├── GatewayService.m     # запросы на бэкенд
│   │   └── GlassesSDKWrapper.m  # обёртка над SDK очков
│   ├── ViewControllers/
│   │   ├── MainViewController.m
│   │   ├── CameraViewController.m
│   │   └── SettingsViewController.m
│   └── Models/
├── SmartGlasses.xcodeproj
└── README.md
```

## API бэкенда (gateway-backend)
- Base URL (dev): `http://localhost:8000`
- Base URL (prod): задаётся через environment variable `GATEWAY_URL`
- Авторизация: Bearer token в заголовке
- Основные эндпоинты (согласуй с gateway-backend репозиторием):
  - `POST /api/v1/audio` — отправка аудио
  - `POST /api/v1/image` — отправка кадра с камеры
  - `POST /api/v1/command` — команда с touch-жеста
  - `GET /api/v1/status` — состояние соединения

## Правила
- Не хардкодить URL и токены — только через Info.plist или env
- Весь SDK очков использовать через GlassesSDKWrapper (не напрямую в VC)
- Каждый сервис — отдельный файл
- Комментарии на русском языке
- Перед любым изменением существующего файла — прочитай его полностью

## Что НЕ трогать
- Папку `../SDK for glasses/` — только читать
- Настройки подписи и provisioning profile в xcodeproj

## Команды
```bash
# сборка через командную строку
xcodebuild -project SmartGlasses.xcodeproj -scheme SmartGlasses -sdk iphonesimulator build

# тесты
xcodebuild test -project SmartGlasses.xcodeproj -scheme SmartGlasses -sdk iphonesimulator
```
