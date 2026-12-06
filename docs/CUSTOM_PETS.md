# Custom Pets & Skin Studio (`pet.json`)

Dots Companion supports instant custom pets on **macOS** and **Windows** without rebuilding the app.

## 1. Built-in Skin Studio (no AI or Blender needed)
Open **Control Center → Appearance → «Конструктор и свои питомцы» → «Конструктор»**:
- Live 3D 360° interactive preview of your pet.
- **Body shape**: `classic`, `round`, `tall`, `chibi`.
- **Ears / Headgear**: `classic`, `cat`, `bunny`, `fox`, `bear`, `antenna`, `headphones`, `horns`, `none` + size slider (`0.7×`–`1.5×`).
- **Accessories**: `none`, `halo`, `crown`, `bow`, `glasses`, `sprout`.
- **Visor Eyes**: `led`, `cat`, `dots`, `star` + soft gradient blush.
- **PBR Materials & Colors**: body color, trim/accent color, eye color, glow color, metalness, roughness, opacity (smoked glass).
- 8 curated starter presets (**Кибер-котик**, **Сакура-кролик**, **Ледяной лис**, **Неон-DJ**, **Золотой король**, **Дымчатый бесёнок**, **Матча-мишка**, **Индиго-хакер**).

## 2. Creating Pets via Any AI Subscription (No API Tokens Needed)
1. Click **«Промпт для ИИ»** in Control Center → Appearance.
2. Paste it into **ChatGPT**, **Claude**, **Gemini**, or any other chat on your regular subscription and add a short description (e.g. *"mint cyberpunk bunny with glowing lavender eyes"*).
3. Copy the returned JSON and click **«Вставить из буфера»** — the pet updates immediately.

## 3. Creating Pets via MCP Agent (Zero Copy-Paste)
If you use **Claude Code**, **Codex CLI**, **Cursor**, or **Antigravity** with `mcp/server.py`, just ask the agent to create a pet using the `companion_save_pet` tool. It writes `<runtime_dir>/pets/<id>.json` and activates it automatically.

## 4. `pet.json` Format
Files live in `~/.config/dots-companion/pets/<id>.json` (override with `DOTS_COMPANION_RUNTIME_DIR`):

```json
{
  "id": "cyber-cat",
  "name": "Кибер-котик",
  "accessory": "none",
  "body": {
    "shape": "round",
    "color": "#191726",
    "trimColor": "#ff4fd8",
    "metalness": 0.35,
    "roughness": 0.28,
    "opacity": 1.0
  },
  "ears": {
    "style": "cat",
    "scale": 1.15
  },
  "visor": {
    "eyeColor": "#ff85eb",
    "eyeGlow": "#ff2ec4",
    "eyeStyle": "cat",
    "blush": true
  }
}
```
