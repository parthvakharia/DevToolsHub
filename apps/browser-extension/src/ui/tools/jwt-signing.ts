import { jwtAlgorithms, signJWT, usesSecret, type JWTAlgorithm } from "../../core/jwt-keys.ts";
import { area, button, find, input, messageOf, picker, setUpCopy, showMessage } from "../dom.ts";

let work = 0; // Goes up when there's newer work, so older results are ignored.

export async function showSigned(): Promise<void> {
  const number = ++work;
  const isCreating = input("jwt-create").checked;
  find("jwt-create-pane").hidden = !isCreating;
  find("jwt-decode-pane").hidden = isCreating;
  const algorithm = picker("sign-algorithm").value as JWTAlgorithm;
  const isSecret = usesSecret(algorithm);
  find("sign-key-title").textContent = isSecret ? "Secret" : "Private key";
  area("sign-key").placeholder = isSecret ? "Shared secret" : "-----BEGIN PRIVATE KEY-----";
  find("sign-key-base64-label").hidden = !isSecret;
  let signed = "";
  let message = "";
  const text = area("sign-key").value;
  if (text) {
    try {
      signed = await signJWT(area("sign-payload").value, algorithm, { text, isBase64: input("sign-key-base64").checked }, input("sign-key-id").value);
    } catch (error) {
      message = messageOf(error);
    }
    if (number !== work) return;
  }
  area("signed").value = signed;
  showMessage("sign-error", message);
  button("copy-signed").disabled = !signed;
}

export function setUpSigning(): void {
  for (const algorithm of jwtAlgorithms) picker("sign-algorithm").add(new Option(algorithm));
  const now = Math.floor(Date.now() / 1000);
  area("sign-payload").value = JSON.stringify({ sub: "1234567890", name: "Test User", iat: now, exp: now + 3600 }, null, 2);
  find("jwt").addEventListener("input", () => void showSigned());
  setUpCopy(button("copy-signed"), () => area("signed").value || undefined);
  void showSigned();
}
