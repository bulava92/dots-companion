import { parseCustomPetFromText, type CustomPetSpec } from "./customPets";
import { t } from "./i18n";

export const SHARED_PET_PREFIX = "DOTS_SKIN_V1:";

export function encodeCustomPetJson(pet: CustomPetSpec, pretty = true): string {
  return JSON.stringify(pet, null, pretty ? 2 : 0);
}

export function encodeSharedPetChatPayload(pet: CustomPetSpec): string {
  return SHARED_PET_PREFIX + encodeCustomPetJson(pet, false);
}

export function parseSharedPetMessage(text: string): CustomPetSpec | null {
  const trimmed = text.trim();
  if (!trimmed.startsWith(SHARED_PET_PREFIX)) return null;
  const jsonPart = trimmed.slice(SHARED_PET_PREFIX.length);
  return parseCustomPetFromText(jsonPart);
}

export function formatSharedPetPreview(text: string): string {
  const trimmed = text.trim();
  if (!trimmed.startsWith(SHARED_PET_PREFIX)) return text;
  const parsed = parseSharedPetMessage(trimmed);
  if (parsed) {
    return t(`✨ Скин Пикси: «${parsed.name}»`, `✨ Pixie Skin: "${parsed.name}"`);
  }
  const match = /"name"\s*:\s*"([^"]+)"/.exec(trimmed);
  if (match && match[1]) {
    return t(`✨ Скин Пикси: «${match[1]}»`, `✨ Pixie Skin: "${match[1]}"`);
  }
  return t("✨ Скин Пикси", "✨ Pixie Skin");
}

export async function copyCustomPetJson(pet: CustomPetSpec): Promise<boolean> {
  try {
    await navigator.clipboard?.writeText(encodeCustomPetJson(pet, true));
    return true;
  } catch {
    return false;
  }
}
