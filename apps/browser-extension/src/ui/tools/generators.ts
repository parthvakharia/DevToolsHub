import { makePassword, makeUUIDs, passwordEntropy, passwordStrength, type PasswordOptions } from "../../core/random.ts";
import { area, button, find, input, picker, setUpCopy } from "../dom.ts";

function generateUUIDs(): void {
  const options = { version: picker("uuid-version").value === "7" ? 7 : 4, count: input("uuid-count").valueAsNumber, uppercase: input("uuid-uppercase").checked, hyphens: input("uuid-hyphens").checked } as const;
  area("uuid-result").value = makeUUIDs(options).join("\n");
}

const passwordOptions = (): PasswordOptions => ({
  length: input("password-length").valueAsNumber,
  lowercase: input("password-lowercase").checked,
  uppercase: input("password-uppercase").checked,
  digits: input("password-digits").checked,
  symbols: input("password-symbols").checked,
  avoidsLookalikes: input("password-lookalikes").checked,
});

export function showPasswordOptions(): void {
  const options = passwordOptions();
  const entropy = passwordEntropy(options);
  const strength = passwordStrength(entropy);
  const shown = find("password-strength");
  shown.textContent = entropy ? `${strength}, about ${Math.floor(entropy)} bits` : "Turn on at least one kind of character.";
  shown.className = strength === "Weak" ? "bad" : strength === "Fair" ? "fair" : "good";
  find("password-length-shown").textContent = String(options.length);
  button("copy-password").disabled = !entropy;
}

function generatePassword(): void {
  area("password-result").value = makePassword(passwordOptions()) ?? "";
  showPasswordOptions();
}

export function setUpGenerators(): void {
  find("uuid").oninput = generateUUIDs;
  input("uuid-count").onchange = () => {
    // Shows the number that was used.
    input("uuid-count").value = String(area("uuid-result").value.split("\n").length);
  };
  button("uuid-generate").onclick = generateUUIDs;
  setUpCopy(button("copy-uuid"), () => area("uuid-result").value);
  generateUUIDs();

  find("password").oninput = generatePassword;
  button("password-generate").onclick = generatePassword;
  setUpCopy(button("copy-password"), () => area("password-result").value || undefined);
  generatePassword();
}
