import { useCallback, useEffect, useState } from "react";
import { getVersion } from "@tauri-apps/api/app";
import { invoke } from "@tauri-apps/api/core";
import { t } from "./i18n";
import { openUrl } from "@tauri-apps/plugin-opener";

export const REPO_SLUG = "bulava92/dots-companion";
const RELEASES_API_URL = `https://api.github.com/repos/${REPO_SLUG}/releases?per_page=10`;
const ALLOWED_DOWNLOAD_PREFIX = `https://github.com/${REPO_SLUG}/releases/download/`;
const LAST_CHECK_KEY = "dots.updater.lastCheckAt";
const CHECK_INTERVAL_MS = 12 * 60 * 60 * 1000;
const FALLBACK_VERSION = "0.5.13";

export interface UpdateRelease {
  version: string;
  tagName: string;
  title: string;
  notes: string;
  htmlUrl: string;
  assetUrl: string | null;
  assetName: string | null;
}

export type UpdateState =
  | { kind: "idle" }
  | { kind: "checking" }
  | { kind: "upToDate" }
  | { kind: "available"; release: UpdateRelease }
  | { kind: "installing"; release: UpdateRelease }
  | { kind: "error"; message: string };

interface GitHubAsset {
  name?: string;
  browser_download_url?: string;
}

interface GitHubReleaseResponse {
  tag_name?: string;
  name?: string;
  body?: string;
  html_url?: string;
  draft?: boolean;
  prerelease?: boolean;
  assets?: GitHubAsset[];
}

export function normalizeVersion(raw: string): string {
  return raw.trim().replace(/^v/i, "");
}

export function isNewerVersion(remote: string, local: string): boolean {
  const parse = (v: string) =>
    normalizeVersion(v)
      .split(".")
      .map((part) => {
        const m = part.match(/^\d+/);
        return m ? Number(m[0]) : 0;
      });
  const r = parse(remote);
  const l = parse(local);
  const len = Math.max(r.length, l.length);
  for (let i = 0; i < len; i++) {
    const rv = r[i] ?? 0;
    const lv = l[i] ?? 0;
    if (rv !== lv) return rv > lv;
  }
  return false;
}

function compactNotes(raw: string): string {
  const lines = raw
    .split(/\r?\n/)
    .map((line) => line.trim())
    .filter((line) => line.length > 0 && !line.startsWith("#") && !line.startsWith("!["));
  const joined = lines.slice(0, 3).join(" • ");
  return joined.length > 180 ? `${joined.slice(0, 177)}…` : joined;
}

async function fetchLatestRelease(currentVersion: string): Promise<UpdateRelease | null> {
  let platform = "x64";
  try {
    platform = await invoke<string>("get_update_platform");
  } catch {
    platform = "x64";
  }

  const res = await fetch(RELEASES_API_URL, {
    headers: { Accept: "application/vnd.github+json" },
    cache: "no-store",
  });
  if (!res.ok) {
    throw new Error(t(`Не удалось проверить релизы (HTTP ${res.status})`, `Failed to check releases (HTTP ${res.status})`));
  }
  const releases = (await res.json()) as GitHubReleaseResponse[];
  try {
    localStorage.setItem(LAST_CHECK_KEY, String(Date.now()));
  } catch {
    // ignore storage errors
  }

  if (!Array.isArray(releases)) {
    return null;
  }

  const expectedAsset =
    platform === "arm64" ? "DotsCompanion-win-arm64.exe" : "DotsCompanion-win-x64.exe";

  for (const data of releases) {
    if (data.draft || data.prerelease || !data.tag_name || !data.html_url) {
      continue;
    }

    const asset = (data.assets ?? []).find((a) => a.name === expectedAsset);
    const assetUrl =
      asset?.browser_download_url && asset.browser_download_url.startsWith(ALLOWED_DOWNLOAD_PREFIX)
        ? asset.browser_download_url
        : null;
    if (!assetUrl) {
      continue;
    }

    const remoteVersion = normalizeVersion(data.tag_name);
    if (!isNewerVersion(remoteVersion, currentVersion)) {
      return null;
    }

    return {
      version: remoteVersion,
      tagName: data.tag_name,
      title: (data.name ?? data.tag_name).trim(),
      notes: compactNotes(data.body ?? ""),
      htmlUrl: data.html_url,
      assetUrl,
      assetName: expectedAsset,
    };
  }

  return null;
}

export function useAppUpdater() {
  const [currentVersion, setCurrentVersion] = useState(FALLBACK_VERSION);
  const [state, setState] = useState<UpdateState>({ kind: "idle" });
  const [dismissed, setDismissed] = useState(false);

  useEffect(() => {
    let active = true;
    void getVersion()
      .then((ver) => {
        if (active && ver) setCurrentVersion(normalizeVersion(ver));
      })
      .catch(() => {
        // browser preview fallback
      });
    return () => {
      active = false;
    };
  }, []);

  const checkForUpdates = useCallback(
    async (userInitiated: boolean) => {
      if (state.kind === "checking" || state.kind === "installing") return;
      if (userInitiated) {
        setDismissed(false);
        setState({ kind: "checking" });
      }
      try {
        const release = await fetchLatestRelease(currentVersion);
        if (release) {
          setDismissed(false);
          setState({ kind: "available", release });
        } else {
          setState(userInitiated ? { kind: "upToDate" } : { kind: "idle" });
        }
      } catch (err) {
        if (userInitiated) {
          setDismissed(false);
          setState({
            kind: "error",
            message: err instanceof Error ? err.message : String(err),
          });
        } else {
          setState({ kind: "idle" });
        }
      }
    },
    [currentVersion, state.kind],
  );

  useEffect(() => {
    const timer = window.setTimeout(() => {
      let last = 0;
      try {
        last = Number(localStorage.getItem(LAST_CHECK_KEY) ?? "0");
      } catch {
        last = 0;
      }
      if (Date.now() - last >= CHECK_INTERVAL_MS) {
        void checkForUpdates(false);
      }
    }, 10_000);
    return () => window.clearTimeout(timer);
  }, [checkForUpdates]);

  const installUpdate = useCallback(async (release: UpdateRelease) => {
    if (!release.assetUrl || !release.assetName) {
      await openUrl(release.htmlUrl);
      return;
    }
    setDismissed(false);
    setState({ kind: "installing", release });
    try {
      await invoke("download_and_install_update", {
        url: release.assetUrl,
        fileName: release.assetName,
      });
    } catch (err) {
      setState({
        kind: "error",
        message: err instanceof Error ? err.message : String(err),
      });
    }
  }, []);

  const openReleasePage = useCallback(async (url: string) => {
    await openUrl(url);
  }, []);

  const dismissBanner = useCallback(() => {
    setDismissed(true);
    setState((prev) => (prev.kind === "error" ? { kind: "idle" } : prev));
  }, []);

  const showBanner = useCallback(() => {
    setDismissed(false);
  }, []);

  return {
    currentVersion,
    state,
    dismissed,
    checkForUpdates,
    installUpdate,
    openReleasePage,
    dismissBanner,
    showBanner,
  };
}
