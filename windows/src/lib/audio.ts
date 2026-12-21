import type { AppSettings, CardChime } from "../types/companion";

let audioCtx: AudioContext | null = null;
let suspendTimer: number | null = null;
let currentSpeechAudio: HTMLAudioElement | null = null;
let currentAbort: AbortController | null = null;

function scheduleAudioSuspend(delayMs = 2500): void {
  if (typeof window === "undefined") return;
  if (suspendTimer !== null) {
    window.clearTimeout(suspendTimer);
  }
  suspendTimer = window.setTimeout(() => {
    suspendTimer = null;
    if (audioCtx && audioCtx.state === "running") {
      void audioCtx.suspend().catch(() => {});
    }
  }, delayMs);
}

function ensureAudioContext(): AudioContext | null {
  if (typeof window === "undefined") return null;
  const Ctor = window.AudioContext || (window as unknown as { webkitAudioContext?: typeof AudioContext }).webkitAudioContext;
  if (!Ctor) return null;
  if (!audioCtx) {
    audioCtx = new Ctor();
  }
  if (suspendTimer !== null) {
    window.clearTimeout(suspendTimer);
    suspendTimer = null;
  }
  if (audioCtx.state === "suspended") {
    void audioCtx.resume().catch(() => {});
  }
  return audioCtx;
}

export function playChime(chime: CardChime, volume = 0.42): void {
  if (chime === "silent") return;
  const ctx = ensureAudioContext();
  if (!ctx) return;

  const now = ctx.currentTime;
  const master = ctx.createGain();
  master.gain.setValueAtTime(Math.max(0.01, Math.min(1, volume)) * 0.35, now);
  master.connect(ctx.destination);

  const playTone = (
    freq: number,
    endFreq: number,
    startOffset: number,
    dur: number,
    type: OscillatorType,
    gainLevel = 1
  ) => {
    const osc = ctx.createOscillator();
    const g = ctx.createGain();
    osc.type = type;
    const t0 = now + startOffset;
    osc.frequency.setValueAtTime(freq, t0);
    if (endFreq !== freq) {
      osc.frequency.exponentialRampToValueAtTime(Math.max(40, endFreq), t0 + dur);
    }
    g.gain.setValueAtTime(0.0001, t0);
    g.gain.linearRampToValueAtTime(gainLevel, t0 + 0.012);
    g.gain.exponentialRampToValueAtTime(0.0001, t0 + dur);
    osc.connect(g);
    g.connect(master);
    osc.start(t0);
    osc.stop(t0 + dur + 0.02);
  };

  switch (chime) {
    case "pop":
      playTone(540, 260, 0, 0.09, "sine", 0.9);
      break;
    case "tink":
      playTone(1318.5, 1318.5, 0, 0.24, "sine", 0.75);
      playTone(1975.5, 1975.5, 0.055, 0.26, "triangle", 0.45);
      break;
    case "glass":
      playTone(1046.5, 1046.5, 0, 0.32, "sine", 0.65);
      playTone(1567.98, 1567.98, 0.04, 0.35, "sine", 0.55);
      break;
    case "purr":
      playTone(146.8, 132.0, 0, 0.22, "triangle", 0.55);
      playTone(220.0, 200.0, 0.04, 0.2, "sine", 0.35);
      break;
    case "ping":
      playTone(880, 880, 0, 0.26, "sine", 0.8);
      break;
    case "hero":
      playTone(523.25, 523.25, 0, 0.16, "triangle", 0.65);
      playTone(659.25, 659.25, 0.08, 0.18, "triangle", 0.7);
      playTone(783.99, 783.99, 0.16, 0.28, "sine", 0.8);
      playTone(1046.5, 1046.5, 0.22, 0.36, "sine", 0.6);
      break;
    case "submarine":
      playTone(392, 370, 0, 0.42, "sine", 0.75);
      playTone(784, 740, 0.02, 0.3, "sine", 0.28);
      break;
    case "bottle":
      playTone(620, 740, 0, 0.11, "sine", 0.85);
      playTone(1240, 1480, 0.01, 0.07, "sine", 0.3);
      break;
    case "blow":
      playTone(440, 660, 0, 0.26, "sine", 0.55);
      playTone(660, 880, 0.09, 0.24, "triangle", 0.35);
      break;
    case "morse":
      playTone(980, 980, 0, 0.07, "sine", 0.7);
      playTone(980, 980, 0.11, 0.16, "sine", 0.7);
      break;
    case "frog":
      playTone(210, 340, 0, 0.08, "sawtooth", 0.35);
      playTone(260, 420, 0.09, 0.1, "triangle", 0.45);
      break;
    case "funk":
      playTone(196, 146.8, 0, 0.12, "triangle", 0.8);
      playTone(392, 293.6, 0.01, 0.1, "sine", 0.45);
      break;
    case "basso":
      playTone(130.8, 98, 0, 0.28, "triangle", 0.85);
      playTone(196, 146.8, 0.02, 0.2, "sine", 0.3);
      break;
  }
  scheduleAudioSuspend(2500);
}

export interface TTSStateListener {
  onChange: (activeText: string | null, loading: boolean) => void;
}

class VoiceTTSService {
  activeText: string | null = null;
  isLoading = false;
  isSpeaking = false;
  private listeners = new Set<TTSStateListener>();

  subscribe(l: TTSStateListener): () => void {
    this.listeners.add(l);
    return () => this.listeners.delete(l);
  }

  private emit() {
    for (const l of this.listeners) {
      l.onChange(this.isSpeaking || this.isLoading ? this.activeText : null, this.isLoading);
    }
  }

  private currentSpeechUrl: string | null = null;

  private revokeCurrentSpeechUrl() {
    if (this.currentSpeechUrl) {
      URL.revokeObjectURL(this.currentSpeechUrl);
      this.currentSpeechUrl = null;
    }
  }

  stop(): void {
    currentAbort?.abort();
    currentAbort = null;
    if (currentSpeechAudio) {
      currentSpeechAudio.pause();
      currentSpeechAudio = null;
    }
    this.revokeCurrentSpeechUrl();
    if (typeof window !== "undefined" && "speechSynthesis" in window) {
      window.speechSynthesis.cancel();
    }
    this.activeText = null;
    this.isLoading = false;
    this.isSpeaking = false;
    this.emit();
  }

  async speak(
    text: string,
    settings: AppSettings,
    options?: { automatic?: boolean; requireAutoSpeak?: boolean; instructions?: string }
  ): Promise<void> {
    const clean = text.trim();
    if (!clean) return;

    if (options?.automatic) {
      if (!settings.voiceEnabled) return;
      if (options.requireAutoSpeak && !settings.autoSpeakCards) return;
    }

    if (this.activeText === clean && (this.isSpeaking || this.isLoading)) {
      this.stop();
      return;
    }

    this.stop();
    this.activeText = clean;

    if (settings.voiceProvider === "openai" && settings.apiKeyOpenAI.trim()) {
      await this.speakOpenAI(clean, settings, options?.instructions);
      return;
    }
    if (settings.voiceProvider === "gemini" && settings.apiKeyGemini.trim()) {
      await this.speakGemini(clean, settings, options?.instructions);
      return;
    }
    if (settings.voiceProvider === "elevenlabs" && (settings.apiKeyElevenLabs ?? "").trim()) {
      await this.speakElevenLabs(clean, settings);
      return;
    }
    if (settings.voiceProvider === "deepseek" && (settings.apiKeyDeepSeek ?? "").trim()) {
      await this.speakDeepSeek(clean, settings);
      return;
    }
    this.speakLocal(clean, settings.voiceName);
  }

  private speakLocal(text: string, preferredVoice: string): void {
    if (typeof window === "undefined" || !("speechSynthesis" in window)) {
      this.activeText = null;
      this.emit();
      return;
    }
    const utter = new SpeechSynthesisUtterance(text);
    const voices = window.speechSynthesis.getVoices();
    const picked =
      voices.find((v) => preferredVoice && v.name === preferredVoice) ||
      voices.find((v) => v.lang.toLowerCase().startsWith("ru")) ||
      voices[0];
    if (picked) utter.voice = picked;
    utter.lang = picked?.lang || "ru-RU";
    utter.rate = 1.03;

    this.isSpeaking = true;
    this.isLoading = false;
    this.emit();

    utter.onend = () => {
      if (this.activeText === text) {
        this.activeText = null;
        this.isSpeaking = false;
        this.emit();
      }
    };
    utter.onerror = () => {
      if (this.activeText === text) {
        this.activeText = null;
        this.isSpeaking = false;
        this.emit();
      }
    };
    window.speechSynthesis.speak(utter);
  }

  private async speakOpenAI(text: string, settings: AppSettings, instructions?: string): Promise<void> {
    const ctrl = new AbortController();
    currentAbort = ctrl;
    this.isLoading = true;
    this.emit();

    try {
      const res = await fetch("https://api.openai.com/v1/audio/speech", {
        method: "POST",
        signal: ctrl.signal,
        headers: {
          "Content-Type": "application/json",
          Authorization: `Bearer ${settings.apiKeyOpenAI.trim()}`,
        },
        body: JSON.stringify({
          model: settings.voiceModel || "gpt-4o-mini-tts",
          voice: settings.voiceName || "coral",
          input: text,
          ...(instructions ? { instructions } : {}),
        }),
      });
      if (!res.ok) throw new Error(`HTTP ${res.status}`);
      const blob = await res.blob();
      const url = URL.createObjectURL(blob);
      this.revokeCurrentSpeechUrl();
      this.currentSpeechUrl = url;
      const audio = new Audio(url);
      currentSpeechAudio = audio;
      this.isLoading = false;
      this.isSpeaking = true;
      this.emit();
      audio.onended = () => {
        if (this.currentSpeechUrl === url) this.revokeCurrentSpeechUrl();
        else URL.revokeObjectURL(url);
        if (currentSpeechAudio === audio) currentSpeechAudio = null;
        this.activeText = null;
        this.isSpeaking = false;
        this.emit();
      };
      audio.onerror = () => {
        if (this.currentSpeechUrl === url) this.revokeCurrentSpeechUrl();
        else URL.revokeObjectURL(url);
        this.stop();
      };
      await audio.play();
    } catch {
      if (!ctrl.signal.aborted) {
        this.speakLocal(text, settings.voiceName);
      }
    }
  }

  private async speakGemini(text: string, settings: AppSettings, instructions?: string): Promise<void> {
    const ctrl = new AbortController();
    currentAbort = ctrl;
    this.isLoading = true;
    this.emit();
    try {
      const model = settings.voiceModel || "gemini-2.5-flash-preview-tts";
      const prompt = instructions ? `${instructions}: ${text}` : text;
      const res = await fetch(
        `https://generativelanguage.googleapis.com/v1beta/models/${encodeURIComponent(model)}:generateContent?key=${encodeURIComponent(settings.apiKeyGemini.trim())}`,
        {
          method: "POST",
          signal: ctrl.signal,
          headers: { "Content-Type": "application/json" },
          body: JSON.stringify({
            contents: [{ parts: [{ text: prompt }] }],
            generationConfig: {
              responseModalities: ["AUDIO"],
              speechConfig: {
                voiceConfig: {
                  prebuiltVoiceConfig: { voiceName: settings.voiceName || "Aoede" },
                },
              },
            },
          }),
        }
      );
      if (!res.ok) throw new Error(`HTTP ${res.status}`);
      const json = (await res.json()) as {
        candidates?: Array<{
          content?: { parts?: Array<{ inlineData?: { data?: string; mimeType?: string } }> };
        }>;
      };
      const inline = json.candidates?.[0]?.content?.parts?.[0]?.inlineData;
      if (!inline?.data) throw new Error("No audio data");
      const raw = Uint8Array.from(atob(inline.data), (c) => c.charCodeAt(0));
      const mime = inline.mimeType || "audio/wav";
      const blob = mime.includes("L16") ? wrapPcm16AsWav(raw, 24000) : new Blob([raw], { type: mime });
      await this.playBlobAudio(blob);
    } catch {
      if (!ctrl.signal.aborted) {
        this.speakLocal(text, settings.voiceName);
      }
    }
  }

  private async playBlobAudio(blob: Blob): Promise<void> {
    const url = URL.createObjectURL(blob);
    this.revokeCurrentSpeechUrl();
    this.currentSpeechUrl = url;
    const audio = new Audio(url);
    currentSpeechAudio = audio;
    this.isLoading = false;
    this.isSpeaking = true;
    this.emit();
    audio.onended = () => {
      if (this.currentSpeechUrl === url) this.revokeCurrentSpeechUrl();
      else URL.revokeObjectURL(url);
      if (currentSpeechAudio === audio) currentSpeechAudio = null;
      this.activeText = null;
      this.isSpeaking = false;
      this.emit();
    };
    audio.onerror = () => {
      if (this.currentSpeechUrl === url) this.revokeCurrentSpeechUrl();
      else URL.revokeObjectURL(url);
      this.stop();
    };
    await audio.play();
  }

  private async speakElevenLabs(text: string, settings: AppSettings): Promise<void> {
    const ctrl = new AbortController();
    currentAbort = ctrl;
    this.isLoading = true;
    this.emit();
    try {
      const voiceId = (settings.voiceName || "").trim() || "21m00Tcm4TlvDq8ikWAM";
      const modelId = (settings.voiceModel || "").trim() || "eleven_flash_v2_5";
      const res = await fetch(
        `https://api.elevenlabs.io/v1/text-to-speech/${encodeURIComponent(voiceId)}`,
        {
          method: "POST",
          signal: ctrl.signal,
          headers: {
            "xi-api-key": (settings.apiKeyElevenLabs ?? "").trim(),
            Accept: "audio/mpeg",
            "Content-Type": "application/json",
          },
          body: JSON.stringify({
            text,
            model_id: modelId,
            voice_settings: { stability: 0.5, similarity_boost: 0.75 },
          }),
        }
      );
      if (!res.ok) throw new Error(`HTTP ${res.status}`);
      const blob = await res.blob();
      await this.playBlobAudio(blob);
    } catch {
      if (!ctrl.signal.aborted) {
        this.speakLocal(text, settings.voiceName);
      }
    }
  }

  private async speakDeepSeek(text: string, settings: AppSettings): Promise<void> {
    const ctrl = new AbortController();
    currentAbort = ctrl;
    this.isLoading = true;
    this.emit();
    try {
      const voiceId = (settings.voiceName || "").trim() || "stella";
      const res = await fetch("https://api.deepseek.com/v1/tools/tts", {
        method: "POST",
        signal: ctrl.signal,
        headers: {
          Authorization: `Bearer ${(settings.apiKeyDeepSeek ?? "").trim()}`,
          "Content-Type": "application/json",
        },
        body: JSON.stringify({
          text,
          voice_id: voiceId,
          format: "wav",
          filter_markdown: true,
        }),
      });
      if (!res.ok) throw new Error(`HTTP ${res.status}`);
      const blob = await res.blob();
      await this.playBlobAudio(blob);
    } catch {
      if (!ctrl.signal.aborted) {
        this.speakLocal(text, settings.voiceName);
      }
    }
  }
}

function wrapPcm16AsWav(pcm: Uint8Array, sampleRate: number): Blob {
  const buf = new ArrayBuffer(44 + pcm.byteLength);
  const view = new DataView(buf);
  const writeStr = (offset: number, s: string) => {
    for (let i = 0; i < s.length; i++) view.setUint8(offset + i, s.charCodeAt(i));
  };
  writeStr(0, "RIFF");
  view.setUint32(4, 36 + pcm.byteLength, true);
  writeStr(8, "WAVE");
  writeStr(12, "fmt ");
  view.setUint32(16, 16, true);
  view.setUint16(20, 1, true);
  view.setUint16(22, 1, true);
  view.setUint32(24, sampleRate, true);
  view.setUint32(28, sampleRate * 2, true);
  view.setUint16(32, 2, true);
  view.setUint16(34, 16, true);
  writeStr(36, "data");
  view.setUint32(40, pcm.byteLength, true);
  new Uint8Array(buf, 44).set(pcm);
  return new Blob([buf], { type: "audio/wav" });
}

export const voiceTTS = new VoiceTTSService();
