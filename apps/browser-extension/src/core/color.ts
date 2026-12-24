/** An sRGB color. Each part is from 0 to 1. */
export type Color = { red: number; green: number; blue: number; alpha: number };

export const white: Color = { red: 1, green: 1, blue: 1, alpha: 1 };

/**
 * Accepts #rgb, #rgba, #rrggbb, #rrggbbaa (with or without #), rgb()/rgba() and hsl()/hsla(),
 * with commas or spaces, and percentages.
 */
export function parseColor(input: string): Color | undefined {
  const text = input.trim().toLowerCase();
  const hex = text.match(/^(?:#|0x|#0x)?([0-9a-f]+)$/)?.[1];
  if (hex && [3, 4, 6, 8].includes(hex.length)) {
    const long = hex.length <= 4 ? hex.replace(/./g, "$&$&") : hex;
    const [red, green, blue, alpha = 1] = long.match(/../g)!.map((pair) => parseInt(pair, 16) / 255);
    return { red: red!, green: green!, blue: blue!, alpha };
  }
  const call = text.match(/^(rgb|hsl)a?\(([^()]*)\)$/);
  if (!call) return undefined;
  // "rgb(1 2 3 / 50%)" and "rgb(1, 2, 3, 0.5)" both work.
  const tokens = call[2]!.split(/[\s,/]+/).filter(Boolean).map((token) => token.match(/^([+-]?(?:\d+\.?\d*|\.\d+))(%|deg)?$/));
  if (tokens.length < 3 || tokens.length > 4 || tokens.includes(null)) return undefined;
  const parts = tokens.map((token) => ({ value: Number(token![1]), isPercent: token![2] === "%" }));
  const fraction = ({ value, isPercent }: { value: number; isPercent: boolean }, whole = 1) => value / (isPercent ? 100 : whole);
  const alpha = parts[3] ? fraction(parts[3]) : 1;
  const isHSL = call[1] === "hsl";
  // Saturation and lightness need % unless written as 0–1.
  const [first, second, third] = parts.slice(0, 3).map((part) => fraction(part, isHSL ? 1 : 255)) as [number, number, number];
  if ([...(isHSL ? [] : [first]), second, third, alpha].some((value) => value < 0 || value > 1)) return undefined;
  return isHSL ? fromHSL(((parts[0]!.value % 360) + 360) % 360, second, third, alpha) : { red: first, green: second, blue: third, alpha };
}

export function fromHSL(hue: number, saturation: number, lightness: number, alpha = 1): Color {
  const channel = (offset: number) => {
    const position = (offset + hue / 30) % 12;
    return lightness - saturation * Math.min(lightness, 1 - lightness) * Math.max(-1, Math.min(position - 3, 9 - position, 1));
  };
  return { red: channel(0), green: channel(8), blue: channel(4), alpha };
}

const byte = (value: number): number => Math.round(value * 255);
const short = (value: number): string => String(Math.round(value * 1000) / 1000);

/** #RRGGBB, or #RRGGBBAA when not opaque. */
export function hexOf({ red, green, blue, alpha }: Color): string {
  const bytes = [red, green, blue, ...(byte(alpha) < 255 ? [alpha] : [])];
  return `#${bytes.map((value) => byte(value).toString(16).padStart(2, "0")).join("").toUpperCase()}`;
}

export const rgbOf = ({ red, green, blue, alpha }: Color): string => `rgb(${byte(red)} ${byte(green)} ${byte(blue)}${alpha < 1 ? ` / ${short(alpha)}` : ""})`;

export function toHSL({ red, green, blue }: Color): [hue: number, saturation: number, lightness: number] {
  const most = Math.max(red, green, blue);
  const difference = most - Math.min(red, green, blue);
  const lightness = most - difference / 2;
  if (!difference) return [0, 0, lightness];
  const hue = most === red ? (green - blue) / difference : most === green ? (blue - red) / difference + 2 : (red - green) / difference + 4;
  return [(hue * 60 + 360) % 360, Math.min(difference / (1 - Math.abs(2 * lightness - 1)), 1), lightness];
}

export function hslOf(color: Color): string {
  const [hue, saturation, lightness] = toHSL(color);
  return `hsl(${Math.round(hue) % 360} ${Math.round(saturation * 100)}% ${Math.round(lightness * 100)}%${color.alpha < 1 ? ` / ${short(color.alpha)}` : ""})`;
}

export const swiftUIOf = ({ red, green, blue, alpha }: Color): string =>
  `Color(red: ${short(red)}, green: ${short(green)}, blue: ${short(blue)}${alpha < 1 ? `, opacity: ${short(alpha)}` : ""})`;

// MARK: Contrast

/** WCAG 2 contrast, from 1 to 21. Transparent colors are placed over the other color first. */
export function contrast(foreground: Color, background: Color): number {
  const back = over(background, white);
  const [light, dark] = [luminance(over(foreground, back)), luminance(back)].sort((a, b) => b - a) as [number, number];
  return (light + 0.05) / (dark + 0.05);
}

function luminance({ red, green, blue }: Color): number {
  const linear = (value: number) => (value <= 0.04045 ? value / 12.92 : ((value + 0.055) / 1.055) ** 2.4);
  return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue);
}

function over(top: Color, base: Color): Color {
  const mix = (a: number, b: number) => a * top.alpha + b * (1 - top.alpha);
  return { red: mix(top.red, base.red), green: mix(top.green, base.green), blue: mix(top.blue, base.blue), alpha: 1 };
}
