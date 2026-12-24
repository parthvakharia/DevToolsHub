import { decodeBase64, encodeBase64, textIn } from "../core/base64.ts";
import { encode } from "../core/bytes.ts";
import { usesSecret, verifyJWT } from "../core/jwt-keys.ts";
import { decodeJWT, timeStatus, type TimeStatus } from "../core/jwt.ts";
import { area, element, find, input, messageOf, save, setUpCopy } from "./dom.ts";
import { colors, paint } from "./highlights.ts";

const jwtSource = find<HTMLTextAreaElement>("jwt-source");
const statuses: Record<TimeStatus, string> = { active: "Not expired", expired: "Expired", notYetValid: "Not valid yet", noExpiry: "No expiry date" };
let removeColors: (() => void)[] = [];

function showCode(id: string, text: string): void {
  const view = find(id);
  view.textContent = text;
  if (view.firstChild) removeColors.push(paint(view.firstChild, colors(text, "json")));
}

export function showJWT(): void {
  removeColors.forEach((remove) => remove());
  removeColors = [];
  const error = find("jwt-error");
  error.hidden = find("jwt-result").hidden = true;
  if (!jwtSource.value.trim()) return;
  try {
    const jwt = decodeJWT(jwtSource.value);
    showCode("jwt-header", jwt.header);
    showCode("jwt-payload", jwt.payload);
    const status = timeStatus(jwt);
    const badge = find("jwt-status");
    badge.textContent = statuses[status];
    badge.className = `badge ${status}`;
    find("jwt-algorithm").textContent = jwt.algorithm;
    const dates = ([["Issued", jwt.issued], ["Valid from", jwt.notBefore], ["Expires", jwt.expires]] as const).filter(([, date]) => date);
    find("jwt-dates").replaceChildren(
      ...dates.flatMap(([name, date]) => [element("dt", "", name), element("dd", "", date!.toLocaleString(undefined, { dateStyle: "medium", timeStyle: "long" }))]),
    );
    find("jwt-result").hidden = false;
    void checkSignature(jwt.algorithm);
  } catch (reason) {
    error.textContent = messageOf(reason);
    error.hidden = false;
  }
}

let checks = 0; // Goes up when there's a newer check, so older results are ignored.

async function checkSignature(algorithm: string): Promise<void> {
  const number = ++checks;
  const key = { text: area("jwt-key").value, isBase64: input("jwt-key-base64").checked };
  const isKnown = /^(HS|RS|PS|ES)\d+$/.test(algorithm);
  const isSecret = usesSecret(algorithm);
  find("jwt-key-base64-label").hidden = !isSecret;
  area("jwt-key").placeholder = isSecret ? "Shared secret" : "-----BEGIN PUBLIC KEY-----";
  let result: [style: string, message: string] = ["muted", "Enter a secret or public key to check who signed this token. Decoding alone doesn’t prove it’s genuine."];
  // Waits for a key, unless the token has a problem no key can solve.
  if (key.text || !isKnown) {
    try {
      result = (await verifyJWT(jwtSource.value, algorithm, key)) ? ["good", "✓ The signature is valid for this key."] : ["bad", "✗ The signature doesn’t match this key."];
    } catch (error) {
      result = ["bad", messageOf(error)];
    }
  }
  if (number !== checks) return;
  [find("jwt-signature").className, find("jwt-signature").textContent] = result;
}

const base64Source = find<HTMLTextAreaElement>("base64-source");
const base64Result = find<HTMLTextAreaElement>("base64-result");
const urlSafe = find<HTMLInputElement>("url-safe");
let isDecoding = true;
let decoded: Uint8Array<ArrayBuffer> | undefined;

export function showBase64(): void {
  const error = find("base64-error");
  error.hidden = true;
  decoded = undefined;
  let text = "";
  let note = "";
  try {
    if (!isDecoding) text = encodeBase64(encode(base64Source.value), urlSafe.checked);
    else if (base64Source.value.trim()) {
      decoded = decodeBase64(base64Source.value);
      const found = textIn(decoded);
      if (found === undefined) note = `This isn’t text. It’s ${decoded.length.toLocaleString()} ${decoded.length === 1 ? "byte" : "bytes"} of other data, which you can save as a file.`;
      text = found ?? "";
    }
  } catch (reason) {
    error.textContent = messageOf(reason);
    error.hidden = false;
  }
  base64Result.value = text;
  find("base64-note").textContent = note;
  find("base64-note").hidden = !note;
  find<HTMLButtonElement>("copy-base64").disabled = !text;
  find("save-base64").hidden = !isDecoding;
  find<HTMLButtonElement>("save-base64").disabled = !decoded?.length;
  find("url-safe-label").hidden = isDecoding;
  find("base64-source-title").textContent = isDecoding ? "Base64" : "Text";
  find("base64-result-title").textContent = isDecoding ? "Text" : "Base64";
  base64Source.placeholder = isDecoding ? "Paste Base64 here" : "Type or paste text here";
  find("base64-decode").setAttribute("aria-pressed", String(isDecoding));
  find("base64-encode").setAttribute("aria-pressed", String(!isDecoding));
}

export function setJWT(text: string): void {
  input("jwt-decode").checked = true;
  jwtSource.value = text.trim();
  showJWT();
}

export function setBase64(text: string): void {
  isDecoding = true;
  base64Source.value = text.trim();
  showBase64();
}

export const getDecoding = (): boolean => isDecoding;
export function setDecoding(decoding: boolean): void {
  isDecoding = decoding;
}

export function setUpDecoders(): void {
  for (const id of ["jwt-source", "jwt-key", "jwt-key-base64"]) find(id).oninput = showJWT;
  for (const part of ["header", "payload"]) setUpCopy(find<HTMLButtonElement>(`copy-jwt-${part}`), () => find(`jwt-${part}`).textContent ?? undefined);

  base64Source.oninput = urlSafe.onchange = showBase64;
  find("base64-decode").onclick = () => setDirection(true);
  find("base64-encode").onclick = () => setDirection(false);
  setUpCopy(find<HTMLButtonElement>("copy-base64"), () => base64Result.value || undefined);
  find("save-base64").onclick = () => decoded && save(decoded, "decoded");
  showBase64();
}

function setDirection(decoding: boolean): void {
  if (isDecoding === decoding) return;
  // Carries on from the result, if there is one.
  if (base64Result.value) base64Source.value = base64Result.value;
  isDecoding = decoding;
  showBase64();
}
