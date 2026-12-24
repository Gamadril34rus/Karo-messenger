# Интеграция приложения ЧАРО с лайт-сервером

Как существующее Flutter-приложение (версия 1.9.5+) подключается к
собственному серверу `server-lite/`.

## Что добавлено в приложение (v1.9.5)

### 1. `lib/core/config/server_config.dart` — настраиваемый адрес

Хранит адрес сервера в `SharedPreferences` (ключ `charo_server_url`).
Пусто → дефолт `https://api.charo.chat`. Нормализует ввод: `localhost`
и IP — по `http://`, домены — по `https://`, срезает хвостовые слэши.

- `ServerConfig.apiBaseUrl` — базовый URL для REST;
- `ServerConfig.wsUrl` — `ws(s)://…/ws` для WebSocket (выводится из apiBaseUrl);
- `ServerConfig.setCustom(url)` — сменить и сохранить (null — сброс);
- `addListener(fn)` — уведомляет ApiClient, Dio меняет baseUrl на лету.

### 2. Точки подключения

| Файл | Изменение |
| --- | --- |
| `core/network/api_client.dart` | `baseUrl: ServerConfig.apiBaseUrl` + подписка на смену адреса |
| `core/network/ws_client.dart` | URL WS берётся из `ServerConfig.wsUrl` (при каждом коннекте) |
| `core/network/interceptors/anti_block_interceptor.dart` | на своём сервере не переключается на зеркальные домены |
| `features/auth/.../login_screen.dart` | сворачиваемая секция «Свой сервер» (адрес, Сохранить, Облачный) |
| `features/auth/.../otp_verification_screen.dart` | зелёная плашка с кодом, если сервер прислал его в ответе `/auth/login` (поле `code`) |
| `features/auth/bloc/auth_bloc.dart` | `AuthOtpSent.devCode` — код пробрасывается на экран |
| `core/data/charo_api_repository.dart` | `login()` читает `code` из ответа (для своих серверов) |
| `scripts/regen_native.sh` | в AndroidManifest добавляется `android:usesCleartextTraffic="true"` (http-серверы в LAN) |

### 3. Флоу входа на своём сервере

```
Экран входа → «Свой сервер» → ввод http://192.168.1.5:3000 → «Сохранить»
→ ввод телефона → «Войти» → POST /api/v1/auth/login
   → ответ содержит code (SMS нет — режим своего сервера)
→ экран кода показывает код плашкой → вводите/копируете → POST /auth/verify
→ токены сохранены → WS подключается к ws://192.168.1.5:3000/ws
```

### 4. Совместимость контрактов

Лайт-сервер реализует ровно те маршруты и форматы, которые приложение
уже использует (сняты с кода приложения и основного сервера):

- **REST**: `/api/v1/auth/{login,verify,register,refresh,logout}`,
  `/users/{me,search,by-phone,:id}`, `/contacts{,/sync}`,
  `/chats{,/:id,/:id/pin,/:id/mute,/:id/archive,/:id/members,/:id/messages,/:id/export}`,
  `/messages/:id{,/react}`, `/calls{,/history}`,
  `/sync/{poll,cursor,send,typing,read,presence,call,p2p-signal}`,
  `/media/upload`, `/settings`, плюс пустые `stories`/`stickers`/`nearby`.
- **WS**: `message.{send,update,delete,new,updated,deleted,status}`,
  `typing{,.stop}`, `read`, `presence`, `ping/pong`,
  `call.{initiate,incoming,offer,answer,ice,hangup,reject}`, `p2p.signal`.
- Формат сообщений: и `snake_case` (`chat_id`, `sender_id`, `created_at`,
  `is_edited`), и camelCase дублируются — приложение парсит оба.
- Long-poll: `{events: [{type, data, timestamp}], cursor: "N-0"}` —
  тот же контракт, что у Redis Streams основного сервера.

### 5. Медиа

Загрузка `multipart/form-data` на `/api/v1/media/upload` → ответ
`{id, url, type, mimeType, sizeBytes}` (как Prisma-модель основного
сервера) → URL вставляется в сообщение, раздаётся с того же сервера
`/media-files/…`. В браузере CORS разрешён (`*`).

### 6. Известные отличия от основного сервера

- `POST /auth/login` дополнительно возвращает `code` (для UI). Основной
  сервер это поле не шлёт — приложение просто не покажет плашку.
- E2EE/Nost-поля (`nostr_npub`, `users/:id/keys`) игнорируются/отдают пусто —
  приложение шлёт свои сообщения и без них (транспорт без E2EE).
- Rate-limit и 2FA не реализованы.

### 7. Проверка вручную

1. `node server-lite/server.js`
2. Веб-клиент `http://localhost:3000`: регистрация двух пользователей в
   двух вкладках браузера, переписка, звонок (микрофон).
3. Приложение: «Свой сервер» → адрес → регистрация → код с плашки → чаты.
4. `npm test` в `server-lite/` — 60 автопроверок.
