<div align="center">

# ЧАРО — мессенджер

**Быстрый. Приватный. Мощный. Работает даже без сервера.**

[![CI/CD](https://github.com/Gamadril34rus/Karo-messenger/actions/workflows/main.yml/badge.svg)](https://github.com/Gamadril34rus/Karo-messenger/actions/workflows/main.yml)
[![Release](https://img.shields.io/github/v/release/Gamadril34rus/Karo-messenger?color=blue)](https://github.com/Gamadril34rus/Karo-messenger/releases)
[![Platforms](https://img.shields.io/badge/platforms-Android%20%7C%20Windows%20%7C%20Linux%20%7C%20Web%20%7C%20iOS%20%7C%20macOS-green)](#установка)

Flutter-мессенджер в духе Telegram: P2P-передача файлов напрямую между устройствами, WebRTC-звонки, 7 тем, 15 языков, встроенные стикеры и озвучка сообщений. **Сервер не обязателен** — есть полностью автономный режим.

</div>

## Установка

Скачайте готовый сборщик со страницы [Releases](https://github.com/Gamadril34rus/Karo-messenger/releases/latest):

| Платформа | Файл | Как запустить |
|---|---|---|
| 🤖 **Android** | `charo-v*-android.apk` | Скачайте и откройте (разрешите установку из неизвестных источников) |
| 🪟 **Windows** | `charo-windows-x64.zip` | Распакуйте, запустите `charo_messenger.exe` |
| 🐧 **Linux** | `charo-linux-x64.tar.gz` | Распакуйте, запустите `bundle/charo_messenger` |
| 🌐 **Web** | [Открыть онлайн](https://gamadril34rus.github.io/Karo-messenger/) | Без установки — работает в браузере |
| 🍎 iOS / macOS | Из исходников | `flutter build ipa` / `flutter build macos` (нужен Xcode) |

**Сервер разворачивать не нужно.** Откройте приложение, нажмите **«Автономный режим — без сервера»** на экране входа — и мессенджер полностью работает офлайн: чаты, сообщения, стикеры, темы, озвучка. Всё хранится в локальной базе SQLite на устройстве, а «ЧАРО Бот» отвечает без сети.

Для общения с другим человеком **без сервера** откройте «Люди рядом» (иконка Wi-Fi на экране чатов): на двух устройствах в одной Wi-Fi сети мессенджер находит их друг другом автоматически и сообщения ходят напрямую — устройство в устройство, без каких-либо посредников. Работает в нативных сборках (Android / Windows / Linux / macOS); в веб-версии — автономный локальный режим.

> Для синхронизации между устройствами есть опциональный сервер (Node.js + Prisma, `server/`) — но это выбор, а не необходимость.

## Скриншоты

| Чаты | Диалог с ботом | Темы оформления | Стикеры |
|:---:|:---:|:---:|:---:|
| ![Чаты](docs/screenshots/02_chats.png) | ![Бот](docs/screenshots/04_bot_reply.png) | ![Темы](docs/screenshots/06_themes.png) | ![Стикеры](docs/screenshots/10_stickers.png) |

<details>
<summary>Ещё скриншоты</summary>

| Заставка | Вход: код страны сам | Выбор страны | Люди рядом |
|:---:|:---:|:---:|:---:|
| ![Заставка](docs/screenshots/00_splash.png) | ![Вход](docs/screenshots/17_login_ru.png) | ![Страны](docs/screenshots/16_country_picker.png) | ![Люди рядом](docs/screenshots/18_nearby.png) |

| Экран входа | Чаты в AMOLED |
|:---:|:---:|
| ![Вход](docs/screenshots/01_login.png) | ![AMOLED](docs/screenshots/08_chats_amoled.png) |

</details>

## Возможности

- **🔗 Прямой режим** — общение между устройствами напрямую, без сервера: устройства в одной Wi-Fi сети находят друг друга (UDP broadcast) и обмениваются сообщениями по TCP. Кнопка «Люди рядом» на экране чатов
- **🔌 Автономный режим** — работа без сервера: локальная база, демо-чаты, локальный бот-собеседник
- **📞 Вход по телефону** — код страны подставляется автоматически по локали устройства (в России — +7), выбор страны из справочника
- **📡 Антиблокировка** — long-polling fallback при блокировке WebSocket, ротация зеркальных доменов, DNS-over-HTTPS, SOCKS5/HTTP-прокси
- **📁 P2P-файлы** — передача файлов напрямую между устройствами через WebRTC DataChannel (сервер — только fallback)
- **📞 WebRTC-звонки** — голосные и видеозвонки
- **🎨 7 тем** — ЧАРО, ЧАРО Тёмная, AMOLED, Tesla, Графит, Изумруд, Лагуна + режим «Как в системе»
- **🌍 15 языков** — русский регион (ru, tt, uk, be, kk) и основные мировые
- **🐼 217 стикеров** — 15 встроенных наборов, перечисляются из манифеста ассетов
- **🔊 TTS и транскрипция** — озвучка и распознавание голосовых сообщений
- **🌙 Режим ЧС** — экономия батареи и трафика при блэкаутах
- **💾 Оффлайн-очередь** — сообщения отправятся при восстановлении сети

## Сборка из исходников

```bash
cd client/flutter
flutter pub get
./scripts/regen_native.sh   # регенерация нативных проектов + drift-кода
flutter run                # или flutter build apk / windows / linux / web
```

Сервер (опционально): `cd server && docker compose -f ../infra/docker/docker-compose.yml up -d`

## Структура

```
client/flutter   — приложение (Flutter, все платформы)
server           — опциональный сервер синхронизации (Node.js, Fastify, Prisma)
infra/           — docker-compose для сервера
docs/screenshots — скриншоты
```

---

© 2024–2026 Бутаев Алексей Юрьевич. Proprietary and Confidential. Все права защищены.
