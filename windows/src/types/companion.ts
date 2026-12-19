import type { PetChatGameState } from "../lib/petChatGames";

export type Effect =
  | "card"
  | "wink"
  | "confetti"
  | "show"
  | "hide"
  | "inspect"
  | "typing"
  | "painting"
  | "thinking"
  | "wave"
  | "nod"
  | "hop"
  | "bow"
  | "double_blink"
  | "tilt"
  | "eye_smile"
  | "pirouette"
  | "backflip"
  | "skillet"
  | "comet"
  | "doze"
  | "heart"
  | "music"
  | "coffee"
  | "working"
  | "idle"
  | "pomodoro"
  | "speak"
  | "timer"
  | "dnd"
  | "magsafe"
  | "pet_select"
  | "shelf_add"
  | "petlink"
  | "clean_mode";

export type CardStyle = "note" | "praise" | "reminder" | "important" | "result";
export type BotSkin = "obsidian" | "ceramic" | "copper" | "smoked";
export type BotEyeColor = "ice" | "amber" | "mint" | "lavender";
export type CardChime =
  | "silent"
  | "pop"
  | "tink"
  | "glass"
  | "purr"
  | "ping"
  | "hero"
  | "submarine"
  | "bottle"
  | "blow"
  | "morse"
  | "frog"
  | "funk"
  | "basso";
export type PomodoroPhase = "idle" | "work" | "break" | "long_break";
export type VoiceProvider = "local" | "openai" | "gemini" | "elevenlabs" | "deepseek";
export type ChatOpenMode = "browser" | "app";

export interface PomodoroConfig {
  workMinutes: number;
  breakMinutes: number;
  longBreakMinutes: number;
  periods: number;
  showTimer: boolean;
  workSound: CardChime;
  breakSound: CardChime;
}

export interface CardSnapshot {
  id: string;
  text: string;
  style: CardStyle;
  filename?: string | null;
  at: number; // unix seconds
  senderName?: string | null;
  reactionEffect?: string | null;
  fromPeer?: boolean;
}

export interface AppSettings {
  companionName: string;
  skin: BotSkin;
  eyeColor: BotEyeColor;
  hdrGlow?: boolean;
  hdrIntensity?: number;
  size: number;
  visible: boolean;
  chime: CardChime;
  hotKeysEnabled: boolean;
  customHotkeys?: Record<string, string | null>;
  gazeTracking: boolean;
  gazeEverywhere: boolean;
  nightVisorEnabled: boolean;
  batteryReactions: boolean;
  dndUntil: number;
  quietCalls: boolean;
  dotsEnabled: boolean;
  chatOpenMode: ChatOpenMode;
  chatAppPath: string;
  chatUrl: string;
  petLinkEnabled: boolean;
  petLinkServerUrl: string;
  petLinkRoomCode: string;
  petLinkE2ee: boolean;
  petLinkDisplayName?: string;
  petLinkDownloadDir?: string;
  clickToMuteMic?: boolean;
  edgeDockEnabled?: boolean;
  cursorShakeSummon?: boolean;
  screenshotToClipboard?: boolean;
  screenshotDeleteOriginal?: boolean;
  autoDockOnCalls?: boolean;
  hideOnFullscreenVideo?: boolean;
  musicReactionEnabled?: boolean;
  healthMonitorEnabled?: boolean;
  pomodoroAutoDnd?: boolean;
  voiceEnabled: boolean;
  autoSpeakCards: boolean;
  voiceProvider: VoiceProvider;
  voiceName: string;
  voiceModel: string;
  apiKeyOpenAI: string;
  apiKeyGemini: string;
  apiKeyElevenLabs?: string;
  apiKeyDeepSeek?: string;
  mascotX: number | null;
  mascotY: number | null;
  pomodoro: PomodoroConfig;
  cardHistory: CardSnapshot[];
  seenCommandIds: string[];
}

export interface PomodoroCommand {
  action?: "start" | "stop" | "pause" | "resume" | "skip" | "config";
  workMinutes?: number;
  breakMinutes?: number;
  longBreakMinutes?: number;
  periods?: number;
  showTimer?: boolean;
  workSound?: CardChime;
  breakSound?: CardChime;
}

export interface TimerCommand {
  action: "start" | "stop" | "cancel" | "pause" | "resume";
  seconds?: number;
  label?: string;
  all?: boolean;
}

export interface DndCommand {
  action: "on" | "off";
  minutes?: number;
}

export interface Command {
  id: string;
  kind: Effect;
  text?: string | null;
  expiresAt: number;
  style?: CardStyle | null;
  filename?: string | null;
  pomodoro?: PomodoroCommand | null;
  instructions?: string | null;
  timer?: TimerCommand | null;
  dnd?: DndCommand | null;
  speak?: boolean | null;
  pet?: { id?: string | null; skin?: string | null; eyeColor?: string | null; random?: boolean | null } | null;
  shelf?: { text?: string | null; url?: string | null; title?: string | null } | null;
  petlink?: { action: string; text?: string | null; effect?: string | null; title?: string | null; style?: string | null; toPeerId?: string | null } | null;
  cleanMode?: { seconds?: number | null } | null;
}

export interface IncomingInboxItem {
  command: Command;
  sourceDir: string;
}

export interface HitRect {
  id: string;
  x: number;
  y: number;
  width: number;
  height: number;
}

export interface MascotLocalPos {
  x: number;
  y: number;
}

export interface CursorTelemetry {
  localX: number;
  localY: number;
  mascotX: number;
  mascotY: number;
  dist: number;
  insideFace: boolean;
  active: boolean;
  everywhere?: boolean;
}

export interface PetLinkPeer {
  peerId: string;
  name: string;
  skin: string;
  eyeColor: string;
  platform: string;
}

export interface PetReplyRef {
  id: string;
  senderName: string;
  text: string;
}

export interface PetLinkMessage {
  id: string;
  direction: "in" | "out";
  kind: "chat" | "reaction" | "card" | "image" | "file" | "game";
  senderName: string;
  senderPlatform: string;
  text: string;
  title?: string | null;
  effect?: string | null;
  style?: CardStyle | null;
  at: number;
  toPeerId?: string | null;
  toName?: string | null;
  imageBase64?: string | null;
  transport?: "lan" | "relay" | null;
  fileName?: string | null;
  fileSize?: number | null;
  savedFilePath?: string | null;
  replyToId?: string | null;
  replyToSender?: string | null;
  replyToText?: string | null;
  reactions?: Record<string, string[]>;
  gameState?: PetChatGameState | null;
}

export type PetLinkStatus = "disabled" | "disconnected" | "connecting" | "connected" | "error";

export interface BootstrapPayload {
  settings: AppSettings;
  mascotPos: MascotLocalPos;
  runtimeDir: string;
  autostartEnabled: boolean;
}

export interface PomodoroStateSnapshot {
  phase: PomodoroPhase;
  running: boolean;
  paused: boolean;
  remainingSeconds: number;
  endsAt: number | null;
  currentPeriod: number;
  totalPeriods: number;
  workMinutes: number;
  breakMinutes: number;
  longBreakMinutes: number;
  showTimer: boolean;
  workSound: string;
  breakSound: string;
  updatedAt: number;
}

export interface DisplayedReceipt {
  id: string;
  kind: string;
  original: boolean;
  working: boolean;
  cardSuppressed: boolean;
  resultAction: "chat" | "downloads" | "none";
  signature: string | null;
  at: number;
  sourceDir?: string;
}

export type VisorMood =
  | { type: "neutral"; blink: number; lookX: number; lookY: number; sly: number }
  | { type: "wink"; amount: number }
  | { type: "happy"; amount: number }
  | { type: "sleepy"; amount: number }
  | { type: "heart"; amount: number }
  | { type: "music"; t: number }
  | { type: "scan"; t: number }
  | { type: "thinking"; t: number }
  | { type: "rainbow"; t: number };

export type Bot3DProp =
  | { type: "none" }
  | { type: "comet"; t: number; amount: number }
  | { type: "coffee"; t: number; amount: number }
  | { type: "skillet"; t: number; amount: number };

export interface Bot3DPose {
  mood: VisorMood;
  skin: BotSkin;
  eyeColor: BotEyeColor;
  prop: Bot3DProp;
  visorLabel: string | null;
  ringAlert: boolean;
  yaw: number;
  pitch: number;
  roll: number;
  scaleX: number;
  scaleY: number;
  scaleZ: number;
  dx: number;
  dy: number;
  workingGlow: number;
  nightDim: boolean;
  hdrGlow?: boolean;
  hdrIntensity?: number;
  earL: number;
  earR: number;
  armL: number;
  armR: number;
}

export type SignatureMotion = "skillet" | "comet" | "doze" | "heart" | "music" | "coffee";

export const SKINS: { id: BotSkin; title: string }[] = [
  { id: "obsidian", title: "Обсидиан + Титан" },
  { id: "ceramic", title: "Матовая керамика" },
  { id: "copper", title: "Тёмная медь" },
  { id: "smoked", title: "Дымчатый прозрачный" },
];

export const EYE_COLORS: {
  id: BotEyeColor;
  title: string;
  primary: string;
  glow: string;
  accent: string;
}[] = [
  {
    id: "ice",
    title: "Ледяной белый",
    primary: "#e6f2ff",
    glow: "#b8adff",
    accent: "#bde0ff",
  },
  {
    id: "amber",
    title: "Янтарный",
    primary: "#ffd67a",
    glow: "#ff9924",
    accent: "#ffc24d",
  },
  {
    id: "mint",
    title: "Мятный",
    primary: "#9efae6",
    glow: "#3de0c2",
    accent: "#66f2cc",
  },
  {
    id: "lavender",
    title: "Лавандовый",
    primary: "#e0c7ff",
    glow: "#a870ff",
    accent: "#c7a8ff",
  },
];

export const SIZE_OPTIONS: { size: number; label: string }[] = [
  { size: 36, label: "Крошечная" },
  { size: 66, label: "Маленькая" },
  { size: 96, label: "Обычная" },
  { size: 126, label: "Крупная" },
  { size: 156, label: "Огромная" },
  { size: 192, label: "Гигантская" },
];

export const CHIME_OPTIONS: { id: CardChime; title: string }[] = [
  { id: "silent", title: "Без звука" },
  { id: "pop", title: "Щелчок" },
  { id: "tink", title: "Колокольчик" },
  { id: "glass", title: "Стекло" },
  { id: "purr", title: "Мурчание" },
  { id: "ping", title: "Сигнал" },
  { id: "hero", title: "Триумф" },
  { id: "submarine", title: "Глубина" },
  { id: "bottle", title: "Бутылочка" },
  { id: "blow", title: "Ветерок" },
  { id: "morse", title: "Морзе" },
  { id: "frog", title: "Квак" },
  { id: "funk", title: "Фанк" },
  { id: "basso", title: "Бас" },
];

export const CARD_STYLE_META: Record<
  CardStyle,
  { label: string; accent: string }
> = {
  note: { label: "DOTS", accent: "#c7a8ff" },
  praise: { label: "ЗДОРОВО", accent: "#66f2c2" },
  reminder: { label: "НАПОМИНАНИЕ", accent: "#8fccff" },
  important: { label: "ВАЖНО", accent: "#ffad52" },
  result: { label: "ГОТОВО", accent: "#c9b0fa" },
};
