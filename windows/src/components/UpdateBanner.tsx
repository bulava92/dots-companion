import React from "react";
import type { UpdateRelease, UpdateState } from "../lib/updater";
import { useUiLanguage } from "../lib/i18n";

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
  const { t } = useUiLanguage();
  if (state.kind === "available") {
    return (
      <button
        type="button"
        className="cc-update-version-btn is-available"
        onClick={onShowBanner}
        title={t(`Доступно обновление v${state.release.version}`, `Update v${state.release.version} available`)}
      >
        ↑ {t(`Доступна v${state.release.version}`, `v${state.release.version} available`)}
      </button>
    );
  }
  if (state.kind === "checking") {
    return <div className="cc-brand-sub">{t("Проверка обновлений…")}</div>;
  }
  if (state.kind === "installing") {
    return <div className="cc-brand-sub is-accent">{t(`Загрузка v${state.release.version}…`, `Downloading v${state.release.version}…`)}</div>;
  }
  if (state.kind === "upToDate") {
    return (
      <button
        type="button"
        className="cc-update-version-btn is-ok"
        onClick={onCheck}
        title={t("Установлена последняя версия. Нажми, чтобы проверить снова.")}
      >
        {t(`v${currentVersion} · Актуально`, `v${currentVersion} · Up to date`)}
      </button>
    );
  }
  return (
    <button
      type="button"
      className="cc-update-version-btn"
      onClick={onCheck}
      title={t("Проверить обновления")}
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
  const { t } = useUiLanguage();
  if (dismissed) return null;

  if (state.kind === "available") {
    const { release } = state;
    return (
      <div className="cc-update-banner">
        <div className="cc-update-banner-text">
          <div className="cc-update-banner-title">
            {t(`Доступно обновление v${release.version}`, `Update v${release.version} available`)}
          </div>
          <div className="cc-update-banner-sub">
            {release.notes || t("Новая версия Dots Companion готова к установке")}
          </div>
        </div>
        <div className="cc-update-banner-actions">
          <button
            type="button"
            className="cc-pill-btn"
            onClick={() => onOpenRelease(release.htmlUrl)}
          >
            {t("Релиз")}
          </button>
          <button
            type="button"
            className="cc-pill-btn is-accent"
            onClick={() => onInstall(release)}
          >
            {t("Обновить")}
          </button>
          <button
            type="button"
            className="cc-update-close"
            onClick={onDismiss}
            aria-label={t("Скрыть")}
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
            {t(
              `Скачиваю и запускаю установщик v${state.release.version}…`,
              `Downloading and launching installer v${state.release.version}…`
            )}
          </div>
          <div className="cc-update-banner-sub">
            {t("Приложение закроется автоматически после запуска установщика")}
          </div>
        </div>
      </div>
    );
  }

  if (state.kind === "error") {
    return (
      <div className="cc-update-banner is-error">
        <div className="cc-update-banner-text">
          <div className="cc-update-banner-title">{t("Не удалось обновить")}</div>
          <div className="cc-update-banner-sub">{state.message}</div>
        </div>
        <div className="cc-update-banner-actions">
          <button type="button" className="cc-pill-btn" onClick={onRetry}>
            {t("Повторить")}
          </button>
          <button
            type="button"
            className="cc-update-close"
            onClick={onDismiss}
            aria-label={t("Скрыть")}
          >
            ×
          </button>
        </div>
      </div>
    );
  }

  return null;
};
