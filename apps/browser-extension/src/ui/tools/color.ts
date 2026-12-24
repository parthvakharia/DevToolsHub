import { contrast, hexOf, hslOf, parseColor, rgbOf, swiftUIOf, type Color } from "../../core/color.ts";
import { button, find, input, showRows } from "../dom.ts";

// Chrome and Edge have this and Firefox doesn't. TypeScript doesn't know it yet.
declare const EyeDropper: { new (): { open(): Promise<{ sRGBHex: string }> } } | undefined;

/** The last color that could be read, which stays while you type. */
let color: Color = parseColor(input("color-source").value)!;

export function showColor(): void {
  const text = input("color-source").value;
  const parsed = parseColor(text);
  find("color-error").hidden = parsed !== undefined || !text.trim();
  color = parsed ?? color;
  input("color-picker").value = hexOf({ ...color, alpha: 1 }).toLowerCase();
  showRows("color-rows", [["HEX", hexOf(color)], ["RGB", rgbOf(color)], ["HSL", hslOf(color)], ["SwiftUI", swiftUIOf(color)]]);

  const background = parseColor(input("color-background").value);
  find("color-background-error").hidden = background !== undefined;
  find("color-contrast").hidden = !background;
  button("color-swap").disabled = !background;
  if (!background) return;
  const ratio = contrast(color, background);
  const sample = find("color-sample");
  sample.style.color = hexOf(color);
  // Transparent backgrounds are measured over white.
  sample.style.background = `linear-gradient(${hexOf(background)}, ${hexOf(background)}), #fff`;
  find("color-ratio").textContent = `${(Math.floor(ratio * 100) / 100).toFixed(2)} : 1`; // Rounding up could show 4.50 for a fail.
  for (const cell of find("color-contrast").querySelectorAll<HTMLElement>("[data-needs]")) {
    const passes = ratio >= Number(cell.dataset.needs);
    cell.textContent = passes ? "✓ Pass" : "✗ Fail";
    cell.className = passes ? "good" : "bad";
  }
}

function setColor(text: string): void {
  input("color-source").value = text;
  showColor();
}

export function setUpColor(): void {
  find("color").oninput = (event) => (event.target === input("color-picker") ? setColor(input("color-picker").value.toUpperCase()) : showColor());
  button("color-swap").onclick = () => {
    const background = input("color-background");
    const old = hexOf(color);
    setColor(hexOf(parseColor(background.value)!));
    background.value = old;
    showColor();
  };
  const pick = button("color-pick");
  pick.hidden = typeof EyeDropper === "undefined";
  pick.onclick = async () => {
    try {
      setColor(hexOf(parseColor((await new EyeDropper!().open()).sRGBHex)!));
    } catch {} // Escape was pressed.
  };
  showColor();
}
