import type { Tool } from "../../tools.ts";
import { showBase64, showJWT } from "../decoders.ts";
import { setUpColor, showColor } from "./color.ts";
import { setUpCron, showCron } from "./cron.ts";
import { setUpDiff, showDiff } from "./diff.ts";
import { setUpGenerators, showPasswordOptions } from "./generators.ts";
import { setUpHash, showHash } from "./hash.ts";
import { setUpSigning, showSigned } from "./jwt-signing.ts";
import { setUpQR, showQR } from "./qr.ts";
import { setUpRegex, showRegex } from "./regex.ts";
import { setUpText, showText } from "./text.ts";
import { setUpTimestamp, showTimestamp } from "./timestamp.ts";
import { setUpURL, showURL } from "./url.ts";

/** Shows each tool's result again, after its fields were changed. */
export const updates: Partial<Record<Tool, () => void>> = {
  jwt() {
    showJWT();
    showSigned();
  },
  base64: showBase64,
  password: showPasswordOptions,
  diff: showDiff,
  timestamp: showTimestamp,
  regex: showRegex,
  hash: showHash,
  url: showURL,
  cron: showCron,
  color: showColor,
  text: showText,
  qr: showQR,
};

export function setUpTools(): void {
  for (const setUp of [setUpSigning, setUpGenerators, setUpDiff, setUpTimestamp, setUpRegex, setUpHash, setUpURL, setUpCron, setUpColor, setUpText, setUpQR]) setUp();
}
