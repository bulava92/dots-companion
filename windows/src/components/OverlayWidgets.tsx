import React from "react";
import { useUiLanguage } from "../lib/i18n";
import {
  Bot3DCanvas,
  ConfettiOverlay,
  PetHeartsOverlay,
  Signature2DOverlay,
} from "./Bot3DCanvas";
import { DropRingOverlay, MicMutedBadge } from "./OverlayDropAndMute";
import { NotificationCard, type ActiveCard } from "./NotificationCard";
import { PomodoroHUD, QuickTimerHUD, QuickTimerInputBubble } from "./TimerHUDs";
import type {
  AppSettings,
  Bot3DPose,
  BotEyeColor,
  Effect,
  MascotLocalPos,
  PomodoroPhase,
  SignatureMotion,
} from "../types/companion";

export const WIN_W = 380;
export const WIN_H = 620;

export const DEFAULT_SETTINGS: AppSettings = {
  companionName: "Dots",
  skin: "obsidian",
  eyeColor: "ice",
  hdrGlow: false,
  hdrIntensity: 1.0,
  size: 96,
  visible: true,
  chime: "tink",
  hotKeysEnabled: true,
  gazeTracking: true,
  gazeEverywhere: false,
  nightVisorEnabled: true,
  batteryReactions: true,
  dndUntil: 0,
  quietCalls: true,
  dotsEnabled: true,
  chatOpenMode: "browser",
  chatAppPath: "",
  chatUrl: "https://chatgpt.com/",
  petLinkEnabled: false,
  petLinkServerUrl: "ws://127.0.0.1:8787/ws",
  petLinkRoomCode: "",
  petLinkE2ee: true,
  petLinkDisplayName: "",
  petLinkDownloadDir: "",
  clickToMuteMic: true,
  edgeDockEnabled: true,
  autoDockOnCalls: true,
  musicReactionEnabled: true,
  healthMonitorEnabled: true,
  pomodoroAutoDnd: false,
  voiceEnabled: true,
  autoSpeakCards: false,
  voiceProvider: "local",
  voiceName: "",
  voiceModel: "gpt-4o-mini-tts",
  apiKeyOpenAI: "",
  apiKeyGemini: "",
  mascotX: null,
  mascotY: null,
  pomodoro: {
    workMinutes: 25,
    breakMinutes: 5,
    longBreakMinutes: 15,
    periods: 4,
    showTimer: true,
    workSound: "tink",
    breakSound: "glass",
  },
  cardHistory: [],
  seenCommandIds: [],
};

export interface ActiveOriginalClip {
  kind: Effect;
  startMs: number;
  durationMs: number;
}

export interface ActiveSignatureClip {
  motion: SignatureMotion;
  startMs: number;
  durationMs: number;
}

export interface QuickTimerState {
  active: boolean;
  finished: boolean;
  paused: boolean;
  remainingSeconds: number;
  totalSeconds: number;
  label: string | null;
}

export interface PomodoroState {
  phase: PomodoroPhase;
  paused: boolean;
  remainingSeconds: number;
  currentPeriod: number;
  phaseAlertActive: boolean;
}

export interface OverlayLayout {
  cardWidth: number;
  qtInputWidth: number;
  faceTop: number;
  faceBottom: number;
  showCardAbove: boolean;
  bubbleLeft: number;
  bubbleTailX: number;
  qtInputLeft: number;
  qtInputTailX: number;
  hudLeft: number;
  hudBelow: boolean;
}

export function isNightHour(d = new Date()): boolean {
  const h = d.getHours();
  return h >= 23 || h < 7;
}

export function isDndActive(settings: AppSettings, nowSec = Date.now() / 1000): boolean {
  return settings.dndUntil < 0 || settings.dndUntil > nowSec;
}

export function computeOverlayLayout(mascotPos: MascotLocalPos, size: number): OverlayLayout {
  const cardWidth = Math.min(284, WIN_W - 18);
  const qtInputWidth = Math.min(264, WIN_W - 18);
  const faceTop = mascotPos.y - size * 0.5;
  const faceBottom = mascotPos.y + size * 0.5;
  const showCardAbove = faceTop >= 180 || faceTop >= WIN_H - faceBottom;
  const bubbleLeft = Math.min(Math.max(8, mascotPos.x - 38), WIN_W - cardWidth - 8);
  const bubbleTailX = Math.min(Math.max(24, mascotPos.x - bubbleLeft), cardWidth - 24);
  const qtInputLeft = Math.min(Math.max(8, mascotPos.x - 38), WIN_W - qtInputWidth - 8);
  const qtInputTailX = Math.min(Math.max(24, mascotPos.x - qtInputLeft), qtInputWidth - 24);
  const hudLeft = Math.min(Math.max(110, mascotPos.x), WIN_W - 110);
  const hudBelow = WIN_H - faceBottom >= 120;

  return {
    cardWidth,
    qtInputWidth,
    faceTop,
    faceBottom,
    showCardAbove,
    bubbleLeft,
    bubbleTailX,
    qtInputLeft,
    qtInputTailX,
    hudLeft,
    hudBelow,
  };
}

export const WorkingBadge: React.FC<{ status: string | null }> = ({ status }) => {
  const { t } = useUiLanguage();
  return (
    <div className="working-badge">
      <span className="working-dot" />
      <span className="working-label">{status ?? t("В работе")}</span>
    </div>
  );
};

export const CLICK_REACTION_POOL: Effect[] = [
  "wink", "wave", "hop", "bow", "eye_smile", "pirouette", "tilt", "nod",
  "skillet", "comet", "heart", "music", "coffee",
];

interface MascotAnchorProps {
  faceRef: React.RefObject<HTMLDivElement>;
  mascotPos: MascotLocalPos;
  size: number;
  dragging: boolean;
  poseRef: React.MutableRefObject<Bot3DPose>;
  burst: boolean;
  petHearts: boolean;
  activeSigMotion: SignatureMotion | null;
  showWorkingBadge: boolean;
  workingStatus: string | null;
  micMuted?: boolean;
  dropTargeted?: boolean;
  dropSendMode?: boolean;
  dropBadgeText?: string;
  accent?: string;
  edgeDock?: { edge: "left" | "right" | "top" | "bottom" | null; tucked: boolean };
  dragHandlers?: {
    onDragEnter: React.DragEventHandler<HTMLDivElement>;
    onDragOver: React.DragEventHandler<HTMLDivElement>;
    onDragLeave: React.DragEventHandler<HTMLDivElement>;
    onDrop: React.DragEventHandler<HTMLDivElement>;
  };
  onPointerDown: React.PointerEventHandler<HTMLDivElement>;
  onPointerMove: React.PointerEventHandler<HTMLDivElement>;
  onPointerUp: React.PointerEventHandler<HTMLDivElement>;
  onPointerCancel: React.PointerEventHandler<HTMLDivElement>;
  onContextMenu: React.MouseEventHandler<HTMLDivElement>;
}

export const MascotAnchor: React.FC<MascotAnchorProps> = ({
  faceRef,
  mascotPos,
  size,
  dragging,
  poseRef,
  burst,
  petHearts,
  activeSigMotion,
  showWorkingBadge,
  workingStatus,
  micMuted = false,
  dropTargeted = false,
  dropSendMode = false,
  dropBadgeText = "",
  accent = "#bde0ff",
  edgeDock,
  dragHandlers,
  onPointerDown,
  onPointerMove,
  onPointerUp,
  onPointerCancel,
  onContextMenu,
}) => {
  let edgeTransform = "none";
  if (edgeDock?.tucked && edgeDock.edge && !dragging) {
    const shift = Math.round(size * 0.62);
    if (edgeDock.edge === "left") edgeTransform = `translateX(${-shift}px) rotate(14deg)`;
    else if (edgeDock.edge === "right") edgeTransform = `translateX(${shift}px) rotate(-14deg)`;
    else if (edgeDock.edge === "top") edgeTransform = `translateY(${-shift}px) rotate(180deg)`;
    else if (edgeDock.edge === "bottom") edgeTransform = `translateY(${shift}px)`;
  }
  return (
  <div
    ref={faceRef}
    className="mascot-anchor"
    style={{
      left: mascotPos.x - size / 2,
      top: mascotPos.y - size / 2,
      width: size,
      height: size,
      cursor: dragging ? "grabbing" : "grab",
      transform: edgeTransform,
      transition: dragging ? "none" : "transform 0.24s cubic-bezier(0.22, 1, 0.36, 1)",
    }}
    onPointerDown={onPointerDown}
    onPointerMove={onPointerMove}
    onPointerUp={onPointerUp}
    onPointerCancel={onPointerCancel}
    onContextMenu={onContextMenu}
    onDragEnter={dragHandlers?.onDragEnter}
    onDragOver={dragHandlers?.onDragOver}
    onDragLeave={dragHandlers?.onDragLeave}
    onDrop={dragHandlers?.onDrop}
  >
    <div className="mascot-canvas-center">
      <Bot3DCanvas size={size} poseRef={poseRef} />
    </div>
    <DropRingOverlay
      size={size}
      active={dropTargeted}
      sendMode={dropSendMode}
      badgeText={dropBadgeText}
      accent={accent}
      mascotX={mascotPos.x}
      mascotY={mascotPos.y}
    />
    <ConfettiOverlay size={size} active={burst} />
    <PetHeartsOverlay size={size} active={petHearts} />
    <Signature2DOverlay motion={activeSigMotion} size={size} />
    <MicMutedBadge size={size} muted={micMuted} />
    {showWorkingBadge && <WorkingBadge status={workingStatus} />}
  </div>
  );
};

interface OverlayFloatingSlotProps {
  qtInputOpen: boolean;
  activeCard: ActiveCard | null;
  layout: OverlayLayout;
  belowHudOffset?: number;
  eyeColor: BotEyeColor;
  companionName: string;
  activeSpeechTarget: boolean;
  canSpeak: boolean;
  allowChatAction: boolean;
  qtInputRef: React.RefObject<HTMLDivElement>;
  cardRef: React.RefObject<HTMLDivElement>;
  onStartQuickTimer: (secs: number, label: string | null) => void;
  onCloseQuickTimer: () => void;
  onSpeak: () => void;
  onCopy: () => void;
  onDismissCard: () => void;
  onCardClick?: () => void;
  isCardPaused?: boolean;
  onCardHoverChange?: (hovering: boolean) => void;
  onReplyPeer: () => void;
  onQuickReplyPeer: (replyText: string) => void;
  onQuickReplyFocus: (focused: boolean) => void;
  onResultAction: () => void;
}

export const OverlayFloatingSlot: React.FC<OverlayFloatingSlotProps> = ({
  qtInputOpen,
  activeCard,
  layout,
  belowHudOffset = 0,
  eyeColor,
  companionName,
  activeSpeechTarget,
  canSpeak,
  allowChatAction,
  qtInputRef,
  cardRef,
  onStartQuickTimer,
  onCloseQuickTimer,
  onSpeak,
  onCopy,
  onDismissCard,
  onCardClick,
  isCardPaused,
  onCardHoverChange,
  onReplyPeer,
  onQuickReplyPeer,
  onQuickReplyFocus,
  onResultAction,
}) => {
  if (qtInputOpen) {
    return (
      <div
        className="floating-slot"
        style={{
          left: layout.qtInputLeft,
          ...(layout.showCardAbove
            ? { bottom: WIN_H - layout.faceTop + 4 }
            : { top: layout.faceBottom + 6 + belowHudOffset }),
        }}
      >
        <QuickTimerInputBubble
          boxRef={qtInputRef}
          eyeColor={eyeColor}
          width={layout.qtInputWidth}
          tailX={layout.qtInputTailX}
          tailPointsDown={layout.showCardAbove}
          onStart={onStartQuickTimer}
          onClose={onCloseQuickTimer}
        />
      </div>
    );
  }

  if (!activeCard) return null;

  return (
    <div
      className="floating-slot"
      style={{
        left: layout.bubbleLeft,
        ...(layout.showCardAbove
          ? { bottom: WIN_H - layout.faceTop + 4 }
          : { top: layout.faceBottom + 6 + belowHudOffset }),
      }}
    >
      <NotificationCard
        key={activeCard.id}
        cardRef={cardRef}
        card={activeCard}
        companionName={companionName}
        eyeColor={eyeColor}
        width={layout.cardWidth}
        tailX={layout.bubbleTailX}
        tailPointsDown={layout.showCardAbove}
        isSpeakingThis={activeSpeechTarget}
        canSpeak={canSpeak}
        allowChatAction={allowChatAction}
        onSpeak={onSpeak}
        onCopy={onCopy}
        onDismiss={onDismissCard}
        onCardClick={onCardClick}
        isPaused={isCardPaused}
        onHoverChange={onCardHoverChange}
        onReplyPeer={onReplyPeer}
        onQuickReplyPeer={onQuickReplyPeer}
        onQuickReplyFocus={onQuickReplyFocus}
        onResultAction={onResultAction}
      />
    </div>
  );
};

interface OverlayHudStackProps {
  pomVisible: boolean;
  qtVisible: boolean;
  pomodoro: PomodoroState;
  qt: QuickTimerState;
  pomodoroConfig: AppSettings["pomodoro"];
  eyeColor: BotEyeColor;
  layout: OverlayLayout;
  isWorking: boolean;
  hasFloatingBubble: boolean;
  pomHudRef: React.RefObject<HTMLDivElement>;
  qtHudRef: React.RefObject<HTMLDivElement>;
  onTogglePomodoroPause: () => void;
  onStopPomodoro: () => void;
  onDismissPomodoroAlert: () => void;
  onToggleQuickTimerPause: () => void;
  onStopQuickTimer: () => void;
}

export const OverlayHudStack: React.FC<OverlayHudStackProps> = ({
  pomVisible,
  qtVisible,
  pomodoro,
  qt,
  pomodoroConfig,
  eyeColor,
  layout,
  isWorking,
  hasFloatingBubble,
  pomHudRef,
  qtHudRef,
  onTogglePomodoroPause,
  onStopPomodoro,
  onDismissPomodoroAlert,
  onToggleQuickTimerPause,
  onStopQuickTimer,
}) => {
  if (!pomVisible && !qtVisible) return null;

  return (
    <div
      className="hud-stack"
      style={{
        left: layout.hudLeft,
        ...(layout.hudBelow
          ? { top: layout.faceBottom + (isWorking ? 26 : 6) }
          : { bottom: WIN_H - layout.faceTop + (hasFloatingBubble ? 148 : 8) }),
      }}
    >
      {pomVisible && (
        <PomodoroHUD
          hudRef={pomHudRef}
          phase={pomodoro.phase}
          paused={pomodoro.paused}
          remainingSeconds={pomodoro.remainingSeconds}
          currentPeriod={pomodoro.currentPeriod}
          config={pomodoroConfig}
          phaseAlertActive={pomodoro.phaseAlertActive}
          eyeColor={eyeColor}
          onTogglePause={onTogglePomodoroPause}
          onStop={onStopPomodoro}
          onDismissAlert={onDismissPomodoroAlert}
        />
      )}
      {qtVisible && (
        <QuickTimerHUD
          hudRef={qtHudRef}
          active={qt.active}
          finished={qt.finished}
          paused={qt.paused}
          remainingSeconds={qt.remainingSeconds}
          totalSeconds={qt.totalSeconds}
          label={qt.label}
          eyeColor={eyeColor}
          onTogglePause={onToggleQuickTimerPause}
          onStop={onStopQuickTimer}
        />
      )}
    </div>
  );
};

export const PreviewControlCenterButton: React.FC<{ onOpen: () => void }> = ({ onOpen }) => {
  const { t } = useUiLanguage();
  if ("__TAURI_INTERNALS__" in window) return null;
  return (
    <button type="button" className="preview-cc-btn" onClick={onOpen}>
      {t("Панель управления")}
    </button>
  );
};
