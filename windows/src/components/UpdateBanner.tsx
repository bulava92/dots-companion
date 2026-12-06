import React from "react";
import type { UpdateRelease, UpdateState } from "../lib/updater";

interface UpdateVersionTriggerProps {
  currentVersion: string;
  state: UpdateState;
  onCheck: () => void;
  onShowBanner: () => void;
}

export const UpdateVersionTrigger: React.FC<UpdateVersionTriggerProps> = ({
  currentVersion,
  state,
  onCheck,
  onShowBanner,
}) => {
  if (state.kind === "available") {
    return (
      <button
        type="button"
        className="cc-update-version-btn is-available"
        onClick={onShowBanner}
        title={`Доступно обновление v${state.release.version}`}
      >
        ↑ Доступна v{state.release.version}
      </button>
    );
  }
  if (state.kind === "checking") {
    return <div className="cc-brand-sub">Проверка обновлений…</div>;
  }
  if (state.kind === "installing") {
    return <div className="cc-brand-sub is-accent">Загрузка v{state.release.version}…</div>;
  }
  if (state.kind === "upToDate") {
    return (
      <button
        type="button"
        className="cc-update-version-btn is-ok"
        onClick={onCheck}
        title="Установлена последняя версия. Нажми, чтобы проверить снова."
      >
        v{currentVersion} · Актуально
      </button>
    );
  }
  return (
    <button
      type="button"
      className="cc-update-version-btn"
      onClick={onCheck}
      title="Проверить обновления"
    >
      Companion v{currentVersion} ↻
    </button>
  );
};

interface UpdateBannerProps {
  state: UpdateState;
  dismissed: boolean;
  onInstall: (release: UpdateRelease) => void;
  onOpenRelease: (url: string) => void;
  onRetry: () => void;
  onDismiss: () => void;
}

export const UpdateBanner: React.FC<UpdateBannerProps> = ({
  state,
  dismissed,
  onInstall,
  onOpenRelease,
  onRetry,
  onDismiss,
}) => {
  if (dismissed) return null;

  if (state.kind === "available") {
    const { release } = state;
    return (
      <div className="cc-update-banner">
        <div className="cc-update-banner-text">
          <div className="cc-update-banner-title">Доступно обновление v{release.version}</div>
          <div className="cc-update-banner-sub">
            {release.notes || "Новая версия Dots Companion готова к установке"}
          </div>
        </div>
        <div className="cc-update-banner-actions">
          <button
            type="button"
            className="cc-pill-btn"
            onClick={() => onOpenRelease(release.htmlUrl)}
          >
            Релиз
          </button>
          <button
            type="button"
            className="cc-pill-btn is-accent"
            onClick={() => onInstall(release)}
          >
            Обновить
          </button>
          <button
            type="button"
            className="cc-update-close"
            onClick={onDismiss}
            aria-label="Скрыть"
          >
            ×
          </button>
        </div>
      </div>
    );
  }

  if (state.kind === "installing") {
    return (
      <div className="cc-update-banner">
        <div className="cc-update-banner-text">
          <div className="cc-update-banner-title">
            Скачиваю и запускаю установщик v{state.release.version}…
          </div>
          <div className="cc-update-banner-sub">
            Приложение закроется автоматически после запуска установщика
          </div>
        </div>
      </div>
    );
  }

  if (state.kind === "error") {
    return (
      <div className="cc-update-banner is-error">
        <div className="cc-update-banner-text">
          <div className="cc-update-banner-title">Не удалось обновить</div>
          <div className="cc-update-banner-sub">{state.message}</div>
        </div>
        <div className="cc-update-banner-actions">
          <button type="button" className="cc-pill-btn" onClick={onRetry}>
            Повторить
          </button>
          <button
            type="button"
            className="cc-update-close"
            onClick={onDismiss}
            aria-label="Скрыть"
          >
            ×
          </button>
        </div>
      </div>
    );
  }

  return null;
};
