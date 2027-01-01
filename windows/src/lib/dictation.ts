import { useCallback, useEffect, useRef, useState } from "react";
import { invoke } from "@tauri-apps/api/core";
import { loadAIBrainConfig, transcribeBlobWithCloud } from "./aiBrain";
import { t } from "./i18n";

export type DictationState = "idle" | "listening" | "transcribing";

const SPEECH_PEAK = 0.05;
const SILENCE_MS = 1800;
const NO_SPEECH_MS = 15000;

/** Global voice dictation: record from the mic, recognise, type the text into the focused app. */
export function useDictation(onError: (message: string) => void) {
  const [state, setState] = useState<DictationState>("idle");
  const [level, setLevel] = useState(0);
  const stopRef = useRef<(() => void) | null>(null);
  const busyRef = useRef(false);

  useEffect(() => () => { stopRef.current?.(); }, []);

  const toggle = useCallback(async () => {
    if (stopRef.current) {
      stopRef.current();
      return;
    }
    if (busyRef.current) return;
    busyRef.current = true;

    let stream: MediaStream | null = null;
    let ctx: AudioContext | null = null;
    let timer: number | undefined;
    const release = () => {
      window.clearInterval(timer);
      stream?.getTracks().forEach((tr) => tr.stop());
      void ctx?.close().catch(() => {});
      stopRef.current = null;
      setLevel(0);
    };
    const finish = () => {
      busyRef.current = false;
      setState("idle");
    };
    const typeText = (text: string) => {
      if (!text.trim()) return;
      invoke("type_text", { text }).catch((err) => onError(String(err)));
    };

    try {
      const { config, externalKeys } = await loadAIBrainConfig();
      if (!navigator.mediaDevices?.getUserMedia) throw new Error(t("Микрофон недоступен в этом окне."));
      try {
        stream = await navigator.mediaDevices.getUserMedia({ audio: true });
      } catch (err) {
        throw new Error(`${t("Нет доступа к микрофону")}: ${err instanceof Error ? err.message : String(err)}`);
      }
      ctx = new AudioContext();
      const analyser = ctx.createAnalyser();
      analyser.fftSize = 512;
      ctx.createMediaStreamSource(stream).connect(analyser);
      const samples = new Uint8Array(analyser.fftSize);

      let stopped = false;
      let stopImpl: () => void = () => {};
      const stop = () => {
        if (stopped) return;
        stopped = true;
        stopImpl();
      };

      if (config.sttProvider === "browser") {
        const SR = (window as any).SpeechRecognition || (window as any).webkitSpeechRecognition;
        if (!SR) throw new Error(t("Встроенное распознавание речи недоступно — выбери OpenAI или DeepSeek ASR в Настройках → Нейросети."));
        const rec = new SR();
        rec.lang = config.sttLocale || "ru-RU";
        rec.interimResults = true;
        rec.continuous = false;
        let finalText = "";
        rec.onresult = (ev: any) => {
          let text = "";
          for (let i = 0; i < ev.results.length; i++) text += ev.results[i][0].transcript;
          finalText = text.trim();
        };
        rec.onerror = (ev: any) => {
          if (ev.error !== "aborted" && ev.error !== "no-speech") {
            onError(`${t("Ошибка распознавания речи")}: ${ev.error}`);
          }
        };
        rec.onend = () => {
          release();
          typeText(finalText);
          finish();
        };
        stopImpl = () => rec.stop();
        rec.start();
      } else {
        const chunks: Blob[] = [];
        const mr = new MediaRecorder(stream);
        mr.ondataavailable = (ev) => {
          if (ev.data.size > 0) chunks.push(ev.data);
        };
        mr.onstop = async () => {
          release();
          const blob = new Blob(chunks, { type: "audio/webm" });
          if (blob.size < 256) return finish();
          setState("transcribing");
          try {
            typeText(await transcribeBlobWithCloud({ blob, config, externalKeys }));
          } catch (err) {
            onError(err instanceof Error ? err.message : String(err));
          }
          finish();
        };
        stopImpl = () => mr.stop();
        mr.start();
      }

      stopRef.current = stop;
      setState("listening");
      const startedAt = Date.now();
      let spoke = false;
      let lastVoice = startedAt;
      timer = window.setInterval(() => {
        analyser.getByteTimeDomainData(samples);
        let peak = 0;
        for (const v of samples) peak = Math.max(peak, Math.abs(v - 128) / 128);
        setLevel(Math.min(1, peak * 3));
        const now = Date.now();
        if (peak > SPEECH_PEAK) {
          spoke = true;
          lastVoice = now;
        } else if (spoke ? now - lastVoice > SILENCE_MS : now - startedAt > NO_SPEECH_MS) {
          stop();
        }
      }, 80);
    } catch (err) {
      release();
      finish();
      onError(err instanceof Error ? err.message : String(err));
    }
  }, [onError]);

  return { state, level, toggle };
}
