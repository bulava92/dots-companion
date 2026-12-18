import {
  powerFileExists,
  powerFileRead,
  powerFileWrite,
  powerOpen,
  powerScreenInfo,
  powerShell,
} from "./tauri";
import { t } from "./i18n";

export type AIComputerAccessMode = "restricted" | "confirmDangerous" | "unrestricted";

export interface PowerToolDef {
  name: string;
  description: string;
  parameters: Record<string, unknown>;
}

export const POWER_TOOLS: PowerToolDef[] = [
  {
    name: "win_shell",
    description:
      "Run a PowerShell command on this Windows PC (powershell.exe -NoProfile -Command). Supports cwd and timeout_seconds (1..120, default 30). Output is truncated to 24 KB.",
    parameters: {
      type: "object",
      properties: {
        command: { type: "string", description: "PowerShell command or script to execute" },
        cwd: { type: "string", description: "Optional working directory (supports ~ or %USERPROFILE%)" },
        timeout_seconds: { type: "integer", description: "Optional timeout in seconds (1..120, default 30)" },
      },
      required: ["command"],
    },
  },
  {
    name: "win_file_read",
    description:
      "Read any text file on this Windows PC (supports ~ and %USERPROFILE%). Optionally slice by 1-based start_line/end_line.",
    parameters: {
      type: "object",
      properties: {
        path: { type: "string", description: "File path (absolute or starting with ~)" },
        start_line: { type: "integer", description: "Optional 1-based start line" },
        end_line: { type: "integer", description: "Optional 1-based end line (inclusive)" },
      },
      required: ["path"],
    },
  },
  {
    name: "win_file_write",
    description:
      "Create, overwrite, or append to any text file on this Windows PC (creates parent directories if needed).",
    parameters: {
      type: "object",
      properties: {
        path: { type: "string", description: "File path (absolute or starting with ~)" },
        content: { type: "string", description: "Text content to write" },
        append: { type: "boolean", description: "If true, append instead of overwriting (default false)" },
      },
      required: ["path", "content"],
    },
  },
  {
    name: "win_open",
    description: "Open any Windows application, file, folder, or URL via shell start.",
    parameters: {
      type: "object",
      properties: {
        target: { type: "string", description: "File path, URL, or application name/command" },
      },
      required: ["target"],
    },
  },
  {
    name: "win_screen_info",
    description: "Inspect visible Windows application window titles and optional clipboard text.",
    parameters: {
      type: "object",
      properties: {
        include_clipboard: { type: "boolean", description: "Include clipboard text preview (default true)" },
      },
    },
  },
];

export const POWER_SYSTEM_PROMPT_FRAGMENT = `FULL COMPUTER ACCESS IS ENABLED. You have direct Windows power tools:
- win_shell: run any PowerShell command (files, git, scripts, processes, network, python/node, system utilities)
- win_file_read / win_file_write: read and edit any file on disk
- win_open: launch apps, open files, folders, or URLs
- win_screen_info: inspect open window titles and clipboard text
Use these tools directly to complete multi-step tasks on the user's PC instead of saying you lack access.
If a tool returns denied_by_user=true, respect the user's refusal immediately and do not try to work around it.`;

const POWER_TOOL_NAMES = new Set(POWER_TOOLS.map((item) => item.name));

export function isPowerToolName(name: string): boolean {
  return POWER_TOOL_NAMES.has(name);
}

export function isFullComputerAccess(mode?: AIComputerAccessMode): boolean {
  return mode === "confirmDangerous" || mode === "unrestricted";
}

export function maxToolStepsForMode(mode?: AIComputerAccessMode): number {
  return isFullComputerAccess(mode) ? 16 : 8;
}

function clipPreview(text: string, maxLen = 320): string {
  const clean = text.trim();
  return clean.length <= maxLen ? clean : `${clean.slice(0, maxLen)}…`;
}

function isSensitiveWindowsPath(raw: string): boolean {
  const lower = raw.trim().toLowerCase().replace(/\//g, "\\");
  const systemPrefixes = [
    "c:\\windows\\",
    "c:\\program files\\",
    "c:\\program files (x86)\\",
    "c:\\programdata\\",
    "\\etc\\",
    "\\system\\",
  ];
  if (systemPrefixes.some((p) => lower.startsWith(p))) return true;
  const sensitiveTokens = ["\\.ssh\\", "\\.aws\\", "\\.gnupg\\", "\\.env", "credentials"];
  return sensitiveTokens.some((tok) => lower.includes(tok));
}

async function assessDanger(
  name: string,
  args: Record<string, unknown>
): Promise<{ reason: string; preview: string } | null> {
  if (name === "win_shell") {
    const cmd = String(args.command ?? "").trim();
    const lower = cmd.toLowerCase();
    const rules: Array<[RegExp, string, string]> = [
      [/\b(remove-item|rm|del|erase|rmdir|rd)\b[^\n]*(-recurse|-force|\/s|\/q|-rf|-fr)/i, "Рекурсивное или принудительное удаление", "Recursive or forced deletion"],
      [/\b(remove-item|rm|del|erase|rmdir|rd)\b/i, "Удаление файлов", "File deletion"],
      [/\b(format-volume|format\s+[a-z]:|diskpart|bcdedit|shutdown|restart-computer|stop-computer|sfc|dism)\b/i, "Системная / административная команда", "System / administrative command"],
      [/\b(stop-process|taskkill)\b/i, "Принудительное завершение процессов", "Terminating processes"],
      [/\b(reg\s+(add|delete)|set-itemproperty|remove-itemproperty|icacls|takeown)\b/i, "Изменение реестра или прав доступа", "Registry or permissions change"],
      [/\b(start-process[^\n]*-verb\s+runas|runas)\b/i, "Запуск с правами администратора", "Running with administrator privileges"],
      [/\b(invoke-expression|iex)\b|\|\s*(powershell|pwsh|cmd)\b/i, "Выполнение динамического скрипта", "Executing dynamic script"],
      [/\bgit\s+(push|reset\s+--hard|clean\s+-[a-z]*f|checkout\s+--)\b/i, "Потенциально необратимая операция Git", "Potentially destructive Git operation"],
      [/(c:\\windows\\|c:\\program files|\\\.ssh\\|\\\.aws\\|\\\.gnupg\\|\\\.env\b)/i, "Обращение к системным или секретным файлам", "Accessing system or credential files"],
    ];
    for (const [re, ru, en] of rules) {
      if (re.test(lower)) {
        return { reason: t(ru, en), preview: clipPreview(cmd) };
      }
    }
    return null;
  }

  if (name === "win_file_write") {
    const path = String(args.path ?? "").trim();
    const append = Boolean(args.append);
    if (isSensitiveWindowsPath(path)) {
      return {
        reason: t("Запись в системный или чувствительный файл", "Writing to a system or sensitive file"),
        preview: path,
      };
    }
    if (!append && path) {
      const exists = await powerFileExists(path).catch(() => false);
      if (exists) {
        return {
          reason: t("Перезапись существующего файла", "Overwriting an existing file"),
          preview: path,
        };
      }
    }
    return null;
  }

  if (name === "win_file_read") {
    const path = String(args.path ?? "").trim();
    const lower = path.toLowerCase().replace(/\//g, "\\");
    if (
      lower.includes("\\.ssh\\") ||
      lower.includes("\\.aws\\") ||
      lower.includes("\\.gnupg\\") ||
      lower.endsWith("\\.env")
    ) {
      return {
        reason: t("Чтение файла с ключами или секретами", "Reading a credentials or secrets file"),
        preview: path,
      };
    }
    return null;
  }

  return null;
}

export async function executePowerTool(
  name: string,
  args: Record<string, unknown>,
  mode: AIComputerAccessMode
): Promise<{ output: string; summary: string }> {
  if (!isFullComputerAccess(mode)) {
    return {
      output: JSON.stringify({ ok: false, error: "Full computer access is disabled in Settings → AI Brain." }),
      summary: t("Доступ к ПК отключён", "PC access disabled"),
    };
  }

  if (mode === "confirmDangerous") {
    const danger = await assessDanger(name, args);
    if (danger) {
      const msg = t(
        `Пикси запрашивает опасное действие.\n\nИнструмент: ${name}\nПричина: ${danger.reason}\n\n${danger.preview}\n\nРазрешить выполнение?`,
        `Pixie requests a sensitive action.\n\nTool: ${name}\nReason: ${danger.reason}\n\n${danger.preview}\n\nAllow execution?`
      );
      const approved = typeof window !== "undefined" ? window.confirm(msg) : false;
      if (!approved) {
        return {
          output: JSON.stringify({
            ok: false,
            denied_by_user: true,
            error: `User denied sensitive action: ${danger.reason}`,
          }),
          summary: t(`Отклонено пользователем: ${name}`, `Denied by user: ${name}`),
        };
      }
    }
  }

  try {
    switch (name) {
      case "win_shell": {
        const command = String(args.command ?? "").trim();
        const cwd = typeof args.cwd === "string" ? args.cwd : undefined;
        const timeoutSeconds =
          typeof args.timeout_seconds === "number" ? args.timeout_seconds : undefined;
        const res = await powerShell({ command, cwd, timeoutSeconds });
        const shortCmd = clipPreview(command.replace(/\s+/g, " "), 42);
        return { output: JSON.stringify(res), summary: `ps: ${shortCmd}` };
      }
      case "win_file_read": {
        const path = String(args.path ?? "").trim();
        const startLine = typeof args.start_line === "number" ? args.start_line : undefined;
        const endLine = typeof args.end_line === "number" ? args.end_line : undefined;
        const res = await powerFileRead({ path, startLine, endLine });
        const base = path.split(/[\\/]/).pop() || path;
        return { output: JSON.stringify(res), summary: t(`Прочитала ${base}`, `Read ${base}`) };
      }
      case "win_file_write": {
        const path = String(args.path ?? "").trim();
        const content = String(args.content ?? "");
        const append = Boolean(args.append);
        const res = await powerFileWrite({ path, content, append });
        const base = path.split(/[\\/]/).pop() || path;
        return { output: JSON.stringify(res), summary: t(`Записала ${base}`, `Wrote ${base}`) };
      }
      case "win_open": {
        const target = String(args.target ?? "").trim();
        const res = await powerOpen(target);
        return { output: JSON.stringify(res), summary: t(`Открыла ${target}`, `Opened ${target}`) };
      }
      case "win_screen_info": {
        const includeClipboard =
          typeof args.include_clipboard === "boolean" ? args.include_clipboard : true;
        const raw = await powerScreenInfo(includeClipboard);
        return { output: raw, summary: t("Проверила экран", "Inspected screen") };
      }
      default:
        return { output: JSON.stringify({ ok: false, error: "unknown power tool" }), summary: name };
    }
  } catch (err) {
    return {
      output: JSON.stringify({ ok: false, error: err instanceof Error ? err.message : String(err) }),
      summary: `${name} error`,
    };
  }
}
