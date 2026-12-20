import React from "react";
import type { UpdateRelease, UpdateState } from "../lib/updater";
import { useUiLanguage } from "../lib/i18n";
import { IconRefresh } from "./Icons";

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
        ↑ v{state.release.version}
      </button>
    );
  }
  if (state.kind === "checking") {
    return <div className="cc-brand-sub">{t("Проверка…")}</div>;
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
        v{currentVersion} · {t("Актуально ✓")}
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
      v{currentVersion}
    </button>
  );
};

interface UpdateSidebarButtonProps {
  currentVersion: string;
  state: UpdateState;
  dismissed: boolean;
  onCheck: () => void;
  onInstall: (release: UpdateRelease) => void;
  onShowBanner: () => void;
}

export const UpdateSidebarButton: React.FC<UpdateSidebarButtonProps> = ({
  currentVersion,
  state,
  dismissed,
  onCheck,
  onInstall,
  onShowBanner,
}) => {
  const { t } = useUiLanguage();

  if (state.kind === "available") {
    return (
      <button
        type="button"
        className="cc-update-sidebar-btn is-available"
        onClick={() => {
          if (dismissed) onShowBanner();
          else onInstall(state.release);
        }}
        title={t(`Доступно обновление v${state.release.version}`, `Update v${state.release.version} available`)}
      >
        <span className="cc-update-sidebar-label">
          {t(`Обновить до v${state.release.version} ↑`, `Update to v${state.release.version} ↑`)}
        </span>
      </button>
    );
  }

  if (state.kind === "checking") {
    return (
      <button type="button" className="cc-update-sidebar-btn is-busy" disabled>
        <span className="cc-update-sidebar-label">{t("Проверка…")}</span>
        <span className="cc-update-sidebar-ver">v{currentVersion}</span>
      </button>
    );
  }

  if (state.kind === "installing") {
    return (
      <button type="button" className="cc-update-sidebar-btn is-available" disabled>
        <span className="cc-update-sidebar-label">
          {t(`Загрузка v${state.release.version}…`, `Downloading v${state.release.version}…`)}
        </span>
      </button>
    );
  }

  if (state.kind === "upToDate") {
    return (
      <button
        type="button"
        className="cc-update-sidebar-btn is-ok"
        onClick={onCheck}
        title={t("Установлена последняя версия. Нажми, чтобы проверить снова.")}
      >
        <span className="cc-update-sidebar-label">{t("Актуально ✓")}</span>
        <span className="cc-update-sidebar-ver">v{currentVersion}</span>
      </button>
    );
  }

  if (state.kind === "error") {
    return (
      <button
        type="button"
        className="cc-update-sidebar-btn is-error"
        onClick={onCheck}
        title={state.message}
      >
        <span className="cc-update-sidebar-label">
          <span>{t("Ошибка")}</span>
          <IconRefresh size={12} />
        </span>
        <span className="cc-update-sidebar-ver">v{currentVersion}</span>
      </button>
    );
  }

  return (
    <button
      type="button"
      className="cc-update-sidebar-btn"
      onClick={onCheck}
      title={t("Проверить обновления")}
    >
      <span className="cc-update-sidebar-label">
        <span>{t("Обновления", "Updates")}</span>
        <IconRefresh size={12} />
      </span>
      <span className="cc-update-sidebar-ver">v{currentVersion}</span>
    </button>
  );
};

interface UpdateSystemRowProps {
  currentVersion: string;
  state: UpdateState;
  onCheck: () => void;
  onInstall: (release: UpdateRelease) => void;
}

export const UpdateSystemRow: React.FC<UpdateSystemRowProps> = ({
  currentVersion,
  state,
  onCheck,
  onInstall,
}) => {
  const { t } = useUiLanguage();

  const subtitle =
    state.kind === "available"
      ? t(
          `v${currentVersion} · Доступна версия v${state.release.version}`,
          `v${currentVersion} · Version v${state.release.version} available`,
        )
      : state.kind === "upToDate"
      ? `v${currentVersion} · ${t("Установлена актуальная версия")}`
      : state.kind === "error"
      ? state.message
      : t(`Текущая версия: v${currentVersion}`, `Current version: v${currentVersion}`);

  const btnClass =
    state.kind === "available"
      ? "cc-pill-btn is-accent"
      : state.kind === "error"
      ? "cc-pill-btn is-warn"
      : "cc-pill-btn";

  const btnLabel =
    state.kind === "checking"
      ? t("Проверка…")
      : state.kind === "installing"
      ? t(`Загрузка v${state.release.version}…`, `Downloading v${state.release.version}…`)
      : state.kind === "available"
      ? t(`Обновить до v${state.release.version} ↑`, `Update to v${state.release.version} ↑`)
      : state.kind === "upToDate"
      ? t("Актуально ✓")
      : state.kind === "error"
      ? t("Ошибка — повторить")
      : t("Проверить обновления");

  return (
    <div className="cc-row-between cc-update-sys-row">
      <div className="cc-update-sys-meta">
        <span className="cc-switch-label">{t("Обновления приложения")}</span>
        <span className="cc-switch-sub">{subtitle}</span>
      </div>
      <button
        type="button"
        className={btnClass}
        disabled={state.kind === "checking" || state.kind === "installing"}
        onClick={() => {
          if (state.kind === "available") onInstall(state.release);
          else onCheck();
        }}
      >
        {btnLabel}
      </button>
    </div>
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
