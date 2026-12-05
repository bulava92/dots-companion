# Dots Companion — Pet Link Relay

Лёгкий zero-dependency WebSocket Relay-сервер на Node.js 20+ для связи питомцев между собой (`macOS ↔ Windows`, `macOS ↔ macOS`, `Windows ↔ Windows`).

- Не требует `npm install` (только `node:http` и `node:crypto`).
- Ничего не хранит на диске и не требует регистрации.
- При включённом E2EE клиенты отправляют только `SHA-256` от кода комнаты и `AES-256-GCM` шифротекст — сервер не видит ни кода комнаты, ни текста сообщений.

## Запуск

```bash
PORT=8787 HOST=0.0.0.0 node relay/server.mjs
```

Проверка здоровья: `GET /health`.

## Тест

```bash
node relay/test.mjs
```

## Nginx reverse proxy (пример под `wss://relay.example.com/pet-relay`)

```nginx
location = /pet-relay {
    proxy_pass http://127.0.0.1:8787/ws;
    proxy_http_version 1.1;
    proxy_set_header Upgrade $http_upgrade;
    proxy_set_header Connection "upgrade";
    proxy_set_header Host $host;
    proxy_read_timeout 3600s;
    proxy_send_timeout 3600s;
}
```

## Поддерживаемые события (прозрачно ретранслируются внутри комнаты)

- `chat` — текстовые сообщения мини-чата
- `reaction` — 3D-реакции с опциональной подписью
- `card` — стилизованные карточки с опциональной озвучкой
- `typing` — индикатор «печатает…»
- `status` — статус присутствия (`free` / `busy` / `call` / `coffee`)
