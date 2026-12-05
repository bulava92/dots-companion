import React, { useEffect, useRef, useState } from "react";
import { Bot3DCanvas } from "./Bot3DCanvas";
import { sampleOriginalMotion, sampleSignatureMotion, SIGNATURE_MOTIONS, getOriginalDuration, getSignatureDuration } from "../lib/animations";
import { playChime } from "../lib/audio";
import {
  getBootstrap,
  listenSettingsUpdated,
  openChat,
  setAutostart,
  triggerAction,
  updateSettings,
} from "../lib/tauri";
import {
  CHIME_OPTIONS,
  EYE_COLORS,
  SIZE_OPTIONS,
  SKINS,
  type AppSettings,
  type Bot3DPose,
  type CardChime,
  type Effect,
  type SignatureMotion,
  type VoiceProvider,
} from "../types/companion";

type TabId = "overview" | "appearance" | "behavior" | "voice" | "pomodoro";

const TABS: { id: TabId; title: string; icon: string }[] = [
  { id: "overview", title: "Обзор", icon: "✦" },
  { id: "appearance", title: "Внешность", icon: "◐" },
  { id: "behavior", title: "Поведение", icon: "⚙" },
  { id: "voice", title: "Звук и голос", icon: "♪" },
  { id: "pomodoro", title: "Помодоро", icon: "⏱" },
];

const BASIC_ANIMATIONS: { title: string; effect: Effect }[] = [
  { title: "Подмигнуть", effect: "wink" },
  { title: "Помахать", effect: "wave" },
  { title: "Подпрыгнуть", effect: "hop" },
  { title: "Пируэт", effect: "pirouette" },
  { title: "Сальто", effect: "backflip" },
  { title: "Конфетти", effect: "confetti" },
];

const SIG_ANIMATIONS: { title: string; effect: SignatureMotion }[] = [
  { title: "Блин в полёте", effect: "skillet" },
  { title: "Карманная комета", effect: "comet" },
  { title: "Клюнула носом", effect: "doze" },
  { title: "Воздушный поцелуй", effect: "heart" },
  { title: "В наушниках", effect: "music" },
  { title: "Кофе-брейк", effect: "coffee" },
];

export const ControlCenter: React.FC = () => {
  const [tab, setTab] = useState<TabId>("overview");
  const [settings, setSettings] = useState<AppSettings | null>(null);
  const [runtimeDir, setRuntimeDir] = useState("");
  const [autostartOn, setAutostartOn] = useState(false);
  const [nameDraft, setNameDraft] = useState("Dots");
  const [chatDraft, setChatDraft] = useState("https://chatgpt.com/");

  const previewClipRef = useRef<{ kind: Effect; start: number; dur: number } | null>(null);
  const poseRef = useRef<Bot3DPose>({
    mood: { type: "neutral", blink: 0, lookX: 0, lookY: 0, sly: 0.35 },
    skin: "obsidian",
    eyeColor: "ice",
    prop: { type: "none" },
    visorLabel: null,
    ringAlert: false,
    yaw: 0,
    pitch: 0,
    roll: 0,
    scaleX: 1,
    scaleY: 1,
    scaleZ: 1,
    dx: 0,
    dy: 0,
    workingGlow: 0,
    nightDim: false,
    earL: 0,
    earR: 0,
    armL: 0,
    armR: 0,
  });

  const refresh = async () => {
    try {
      const boot = await getBootstrap();
      setSettings(boot.settings);
      setRuntimeDir(boot.runtimeDir);
      setAutostartOn(boot.autostartEnabled);
      setNameDraft(boot.settings.companionName || "Dots");
      setChatDraft(boot.settings.chatUrl || "https://chatgpt.com/");
    } catch {
      // ignore
    }
  };

  useEffect(() => {
    void refresh();
    let unlisten: (() => void) | undefined;
    listenSettingsUpdated(() => void refresh())
      .then((fn) => {
        unlisten = fn;
      })
      .catch(() => {});
    return () => unlisten?.();
  }, []);

  useEffect(() => {
    let raf = 0;
    const tick = (nowMs: number) => {
      if (settings) {
        const clip = previewClipRef.current;
        if (clip) {
          const t = Math.min(1, (nowMs - clip.start) / 1000 / clip.dur);
          if (t >= 1) {
            previewClipRef.current = null;
          } else {
            const p = SIGNATURE_MOTIONS.has(clip.kind as SignatureMotion)
              ? sampleSignatureMotion(clip.kind as SignatureMotion, t)
              : sampleOriginalMotion(clip.kind, t);
            poseRef.current = {
              ...p,
              skin: settings.skin,
              eyeColor: settings.eyeColor,
              visorLabel: null,
              ringAlert: false,
              scaleZ: (p.scaleX + p.scaleY) * 0.5,
              workingGlow: 0,
              nightDim: false,
            };
            raf = requestAnimationFrame(tick);
            return;
          }
        }

        const t = nowMs / 1000;
        poseRef.current = {
          mood: { type: "neutral", blink: 0, lookX: Math.sin(t * 0.7) * 0.25, lookY: 0, sly: 0.35 },
          skin: settings.skin,
          eyeColor: settings.eyeColor,
          prop: { type: "none" },
          visorLabel: null,
          ringAlert: false,
          yaw: Math.sin(t * 0.7) * 8,
          pitch: Math.sin(t * 1.1) * 3,
          roll: Math.sin(t * 0.9) * 1.5,
          scaleX: 1,
          scaleY: 1,
          scaleZ: 1,
          dx: 0,
          dy: Math.sin(t * 1.6) * 0.015,
          workingGlow: 0,
          nightDim: false,
          earL: 0,
          earR: 0,
          armL: 0,
          armR: 0,
        };
      }
      raf = requestAnimationFrame(tick);
    };
    raf = requestAnimationFrame(tick);
    return () => cancelAnimationFrame(raf);
  }, [settings]);

  const patchSettings = async (patch: Partial<AppSettings>) => {
    if (!settings) return;
    const next = { ...settings, ...patch };
    setSettings(next);
    const saved = await updateSettings(next);
    setSettings(saved);
  };

  const patchPomodoro = async (patch: Partial<AppSettings["pomodoro"]>) => {
    if (!settings) return;
    await patchSettings({ pomodoro: { ...settings.pomodoro, ...patch } });
  };

  const playPreviewAndMascot = (effect: Effect) => {
    const dur = SIGNATURE_MOTIONS.has(effect as SignatureMotion)
      ? getSignatureDuration(effect as SignatureMotion)
      : getOriginalDuration(effect);
    previewClipRef.current = { kind: effect, start: performance.now(), dur };
    void triggerAction({ type: "animate", effect });
  };

  if (!settings) {
    return <div className="cc-loading">Загрузка настроек…</div>;
  }

  const dndActive = settings.dndUntil < 0 || settings.dndUntil > Date.now() / 1000;

  return (
    <div className="cc-shell">
      <aside className="cc-sidebar">
        <div className="cc-brand">
          <span className="cc-brand-dot" />
          <div>
            <div className="cc-brand-title">{settings.companionName || "Dots"}</div>
            <div className="cc-brand-sub">Windows Edition</div>
          </div>
        </div>

        <nav className="cc-nav">
          {TABS.map((t) => (
            <button
              key={t.id}
              type="button"
              className={`cc-nav-item ${tab === t.id ? "is-active" : ""}`}
              onClick={() => setTab(t.id)}
            >
              <span className="cc-nav-icon">{t.icon}</span>
              <span>{t.title}</span>
            </button>
          ))}
        </nav>

        <div className="cc-sidebar-footer">
          <button
            type="button"
            className="cc-btn cc-btn-secondary"
            onClick={() => void openChat()}
          >
            Открыть чат
          </button>
          <button
            type="button"
            className="cc-btn cc-btn-ghost"
            onClick={() => void patchSettings({ visible: !settings.visible })}
          >
            {settings.visible ? "Спрятать маскота" : "Показать маскота"}
          </button>
        </div>
      </aside>

      <main className="cc-main">
        {tab === "overview" && (
          <div className="cc-page">
            <h1 className="cc-h1">Обзор</h1>
            <div className="cc-hero-card">
              <div
                className="cc-preview-box"
                onClick={() => playPreviewAndMascot("wink")}
                title="Нажми, чтобы подмигнуть"
              >
                <Bot3DCanvas size={118} poseRef={poseRef} />
              </div>
              <div className="cc-hero-info">
                <div className="cc-hero-title">{settings.companionName || "Dots"} Companion</div>
                <div className="cc-hero-sub">
                  Папка протокола (MCP / inbox):
                  <code className="cc-code">{runtimeDir || "%APPDATA%\\dots-companion"}</code>
                </div>
                <div className="cc-pill-row">
                  <button
                    type="button"
                    className="cc-btn"
                    onClick={() => void triggerAction({ type: "toggleQuickTimer" })}
                  >
                    Быстрый таймер
                  </button>
                  <button
                    type="button"
                    className="cc-btn cc-btn-secondary"
                    onClick={() => playPreviewAndMascot("confetti")}
                  >
                    Конфетти
                  </button>
                </div>
              </div>
            </div>

            <div className="cc-section">
              <h2 className="cc-h2">Анимации</h2>
              <div className="cc-chip-grid">
                {[...BASIC_ANIMATIONS, ...SIG_ANIMATIONS].map((a) => (
                  <button
                    key={a.effect}
                    type="button"
                    className="cc-chip"
                    onClick={() => playPreviewAndMascot(a.effect)}
                  >
                    {a.title}
                  </button>
                ))}
              </div>
            </div>

            <div className="cc-section">
              <div className="cc-section-head">
                <h2 className="cc-h2">История карточек ({settings.cardHistory.length})</h2>
                {settings.cardHistory.length > 0 && (
                  <button
                    type="button"
                    className="cc-link-btn"
                    onClick={() => void patchSettings({ cardHistory: [] })}
                  >
                    Очистить
                  </button>
                )}
              </div>
              {settings.cardHistory.length === 0 ? (
                <div className="cc-muted">Пока нет ни одной карточки.</div>
              ) : (
                <div className="cc-history-list">
                  {settings.cardHistory.map((item, idx) => (
                    <button
                      key={item.id}
                      type="button"
                      className="cc-history-item"
                      onClick={() =>
                        void triggerAction({ type: "reopenHistory", index: idx })
                      }
                    >
                      <span className="cc-history-style">{item.style.toUpperCase()}</span>
                      <span className="cc-history-text">{item.text}</span>
                    </button>
                  ))}
                </div>
              )}
            </div>
          </div>
        )}

        {tab === "appearance" && (
          <div className="cc-page">
            <h1 className="cc-h1">Внешность</h1>
            <div className="cc-section">
              <label className="cc-label">Имя компаньона</label>
              <div className="cc-inline-row">
                <input
                  className="cc-input"
                  value={nameDraft}
                  onChange={(e) => setNameDraft(e.target.value)}
                  onBlur={() =>
                    void patchSettings({ companionName: nameDraft.trim() || "Dots" })
                  }
                  onKeyDown={(e) => {
                    if (e.key === "Enter") {
                      void patchSettings({ companionName: nameDraft.trim() || "Dots" });
                    }
                  }}
                />
              </div>
            </div>

            <div className="cc-section">
              <label className="cc-label">Корпус (Skin)</label>
              <div className="cc-option-grid">
                {SKINS.map((s) => (
                  <button
                    key={s.id}
                    type="button"
                    className={`cc-option-card ${settings.skin === s.id ? "is-selected" : ""}`}
                    onClick={() => void patchSettings({ skin: s.id })}
                  >
                    {s.title}
                  </button>
                ))}
              </div>
            </div>

            <div className="cc-section">
              <label className="cc-label">Цвет LED-глаз</label>
              <div className="cc-option-grid">
                {EYE_COLORS.map((c) => (
                  <button
                    key={c.id}
                    type="button"
                    className={`cc-option-card ${settings.eyeColor === c.id ? "is-selected" : ""}`}
                    onClick={() => void patchSettings({ eyeColor: c.id })}
                  >
                    <span
                      className="cc-swatch"
                      style={{ backgroundColor: c.primary, boxShadow: `0 0 8px ${c.glow}` }}
                    />
                    {c.title}
                  </button>
                ))}
              </div>
            </div>

            <div className="cc-section">
              <label className="cc-label">Размер маскота</label>
              <div className="cc-pill-row">
                {SIZE_OPTIONS.map((opt) => (
                  <button
                    key={opt.size}
                    type="button"
                    className={`cc-chip ${Math.abs(settings.size - opt.size) < 1 ? "is-selected" : ""}`}
                    onClick={() => void patchSettings({ size: opt.size })}
                  >
                    {opt.label} ({opt.size})
                  </button>
                ))}
              </div>
            </div>
          </div>
        )}

        {tab === "behavior" && (
          <div className="cc-page">
            <h1 className="cc-h1">Поведение и система</h1>

            <div className="cc-section cc-toggle-list">
              <label className="cc-toggle">
                <span>Автозапуск при входе в Windows</span>
                <input
                  type="checkbox"
                  checked={autostartOn}
                  onChange={(e) => {
                    void setAutostart(e.target.checked).then(setAutostartOn);
                  }}
                />
              </label>
              <label className="cc-toggle">
                <span>Глобальные горячие клавиши</span>
                <input
                  type="checkbox"
                  checked={settings.hotKeysEnabled}
                  onChange={(e) => void patchSettings({ hotKeysEnabled: e.target.checked })}
                />
              </label>
              <label className="cc-toggle">
                <span>Следить взглядом за курсором</span>
                <input
                  type="checkbox"
                  checked={settings.gazeTracking}
                  onChange={(e) => void patchSettings({ gazeTracking: e.target.checked })}
                />
              </label>
              <label className="cc-toggle">
                <span>Ночной визор (янтарный димминг 23:00–07:00)</span>
                <input
                  type="checkbox"
                  checked={settings.nightVisorEnabled}
                  onChange={(e) => void patchSettings({ nightVisorEnabled: e.target.checked })}
                />
              </label>
              <label className="cc-toggle">
                <span>Реакция на низкий заряд батареи</span>
                <input
                  type="checkbox"
                  checked={settings.batteryReactions}
                  onChange={(e) => void patchSettings({ batteryReactions: e.target.checked })}
                />
              </label>
              <label className="cc-toggle">
                <span>Тихо во время режима «Не беспокоить»</span>
                <input
                  type="checkbox"
                  checked={settings.quietCalls}
                  onChange={(e) => void patchSettings({ quietCalls: e.target.checked })}
                />
              </label>
            </div>

            <div className="cc-section">
              <label className="cc-label">Не беспокоить</label>
              <div className="cc-pill-row">
                <button
                  type="button"
                  className={`cc-chip ${!dndActive ? "is-selected" : ""}`}
                  onClick={() => void patchSettings({ dndUntil: 0 })}
                >
                  Выключено
                </button>
                <button
                  type="button"
                  className="cc-chip"
                  onClick={() => void patchSettings({ dndUntil: Date.now() / 1000 + 1800 })}
                >
                  30 минут
                </button>
                <button
                  type="button"
                  className="cc-chip"
                  onClick={() => void patchSettings({ dndUntil: Date.now() / 1000 + 3600 })}
                >
                  1 час
                </button>
                <button
                  type="button"
                  className={`cc-chip ${settings.dndUntil < 0 ? "is-selected" : ""}`}
                  onClick={() => void patchSettings({ dndUntil: -1 })}
                >
                  До отмены
                </button>
              </div>
            </div>

            <div className="cc-section">
              <label className="cc-label">URL чата (открывается двойным кликом и Ctrl+Alt+A)</label>
              <input
                className="cc-input"
                value={chatDraft}
                onChange={(e) => setChatDraft(e.target.value)}
                onBlur={() => void patchSettings({ chatUrl: chatDraft.trim() || "https://chatgpt.com/" })}
              />
            </div>

            <div className="cc-section">
              <label className="cc-label">Глобальные хоткеи Windows</label>
              <div className="cc-shortcuts-box">
                <div><code>Ctrl + Alt + A</code> — Открыть чат</div>
                <div><code>Ctrl + Alt + H</code> — Показать / спрятать Dots</div>
                <div><code>Ctrl + Alt + T</code> — Быстрый таймер</div>
                <div><code>Ctrl + Alt + K</code> — Панель управления</div>
              </div>
            </div>
          </div>
        )}

        {tab === "voice" && (
          <div className="cc-page">
            <h1 className="cc-h1">Звук и голос</h1>

            <div className="cc-section">
              <label className="cc-label">Звук карточки</label>
              <div className="cc-pill-row">
                {CHIME_OPTIONS.map((c) => (
                  <button
                    key={c.id}
                    type="button"
                    className={`cc-chip ${settings.chime === c.id ? "is-selected" : ""}`}
                    onClick={() => {
                      playChime(c.id, 0.45);
                      void patchSettings({ chime: c.id });
                    }}
                  >
                    {c.title}
                  </button>
                ))}
              </div>
            </div>

            <div className="cc-section cc-toggle-list">
              <label className="cc-toggle">
                <span>Включить озвучку (Voice TTS)</span>
                <input
                  type="checkbox"
                  checked={settings.voiceEnabled}
                  onChange={(e) => void patchSettings({ voiceEnabled: e.target.checked })}
                />
              </label>
              <label className="cc-toggle">
                <span>Автоматически озвучивать входящие карточки</span>
                <input
                  type="checkbox"
                  checked={settings.autoSpeakCards}
                  onChange={(e) => void patchSettings({ autoSpeakCards: e.target.checked })}
                />
              </label>
            </div>

            <div className="cc-section">
              <label className="cc-label">Провайдер озвучки</label>
              <div className="cc-pill-row">
                {(
                  [
                    ["local", "Windows (локальный)"],
                    ["openai", "OpenAI TTS"],
                    ["gemini", "Gemini TTS"],
                  ] as [VoiceProvider, string][]
                ).map(([id, label]) => (
                  <button
                    key={id}
                    type="button"
                    className={`cc-chip ${settings.voiceProvider === id ? "is-selected" : ""}`}
                    onClick={() => void patchSettings({ voiceProvider: id })}
                  >
                    {label}
                  </button>
                ))}
              </div>
            </div>

            {settings.voiceProvider !== "local" && (
              <div className="cc-section">
                <label className="cc-label">
                  {settings.voiceProvider === "openai" ? "OpenAI API Key" : "Gemini API Key"}
                </label>
                <input
                  type="password"
                  className="cc-input"
                  placeholder="sk-... / AIza..."
                  value={
                    settings.voiceProvider === "openai"
                      ? settings.apiKeyOpenAI
                      : settings.apiKeyGemini
                  }
                  onChange={(e) =>
                    void patchSettings(
                      settings.voiceProvider === "openai"
                        ? { apiKeyOpenAI: e.target.value }
                        : { apiKeyGemini: e.target.value }
                    )
                  }
                />
                <label className="cc-label" style={{ marginTop: 10 }}>
                  Голос (например coral / Aoede)
                </label>
                <input
                  className="cc-input"
                  value={settings.voiceName}
                  onChange={(e) => void patchSettings({ voiceName: e.target.value })}
                />
              </div>
            )}
          </div>
        )}

        {tab === "pomodoro" && (
          <div className="cc-page">
            <h1 className="cc-h1">Помодоро</h1>

            <div className="cc-section">
              <div className="cc-pill-row">
                <button
                  type="button"
                  className="cc-btn"
                  onClick={() => void triggerAction({ type: "pomodoroToggle" })}
                >
                  Старт / Стоп
                </button>
                <button
                  type="button"
                  className="cc-btn cc-btn-secondary"
                  onClick={() => void triggerAction({ type: "pomodoroPause" })}
                >
                  Пауза / Продолжить
                </button>
                <button
                  type="button"
                  className="cc-btn cc-btn-ghost"
                  onClick={() => void triggerAction({ type: "pomodoroSkip" })}
                >
                  Следующий этап
                </button>
              </div>
            </div>

            <div className="cc-section">
              <label className="cc-toggle">
                <span>Показывать плавающий HUD-таймер</span>
                <input
                  type="checkbox"
                  checked={settings.pomodoro.showTimer}
                  onChange={(e) => void patchPomodoro({ showTimer: e.target.checked })}
                />
              </label>
            </div>

            <div className="cc-section">
              <label className="cc-label">Работа (мин)</label>
              <div className="cc-pill-row">
                {[15, 20, 25, 30].map((m) => (
                  <button
                    key={m}
                    type="button"
                    className={`cc-chip ${settings.pomodoro.workMinutes === m ? "is-selected" : ""}`}
                    onClick={() => void patchPomodoro({ workMinutes: m })}
                  >
                    {m} мин
                  </button>
                ))}
              </div>
            </div>

            <div className="cc-section">
              <label className="cc-label">Короткий перерыв (мин)</label>
              <div className="cc-pill-row">
                {[5, 10, 15].map((m) => (
                  <button
                    key={m}
                    type="button"
                    className={`cc-chip ${settings.pomodoro.breakMinutes === m ? "is-selected" : ""}`}
                    onClick={() => void patchPomodoro({ breakMinutes: m })}
                  >
                    {m} мин
                  </button>
                ))}
              </div>
            </div>

            <div className="cc-section">
              <label className="cc-label">Периодов до большого перерыва</label>
              <div className="cc-pill-row">
                {[2, 3, 4, 6].map((n) => (
                  <button
                    key={n}
                    type="button"
                    className={`cc-chip ${settings.pomodoro.periods === n ? "is-selected" : ""}`}
                    onClick={() => void patchPomodoro({ periods: n })}
                  >
                    {n}
                  </button>
                ))}
              </div>
            </div>

            <div className="cc-section">
              <label className="cc-label">Большой перерыв (мин)</label>
              <div className="cc-pill-row">
                {[15, 20, 25, 30].map((m) => (
                  <button
                    key={m}
                    type="button"
                    className={`cc-chip ${settings.pomodoro.longBreakMinutes === m ? "is-selected" : ""}`}
                    onClick={() => void patchPomodoro({ longBreakMinutes: m })}
                  >
                    {m} мин
                  </button>
                ))}
              </div>
            </div>

            <div className="cc-section">
              <label className="cc-label">Звук работы / перерыва</label>
              <div className="cc-inline-row">
                <select
                  className="cc-select"
                  value={settings.pomodoro.workSound}
                  onChange={(e) => {
                    const c = e.target.value as CardChime;
                    playChime(c, 0.4);
                    void patchPomodoro({ workSound: c });
                  }}
                >
                  {CHIME_OPTIONS.map((c) => (
                    <option key={c.id} value={c.id}>
                      Работа: {c.title}
                    </option>
                  ))}
                </select>
                <select
                  className="cc-select"
                  value={settings.pomodoro.breakSound}
                  onChange={(e) => {
                    const c = e.target.value as CardChime;
                    playChime(c, 0.4);
                    void patchPomodoro({ breakSound: c });
                  }}
                >
                  {CHIME_OPTIONS.map((c) => (
                    <option key={c.id} value={c.id}>
                      Перерыв: {c.title}
                    </option>
                  ))}
                </select>
              </div>
            </div>
          </div>
        )}
      </main>
    </div>
  );
};
