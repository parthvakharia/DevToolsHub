import { makeQR, qrLimit, type Correction } from "../../core/qr.ts";
import { splitURL } from "../../core/url.ts";
import { area, button, find, picker, save, setUpCopy, showMessage } from "../dom.ts";

const canvas = find<HTMLCanvasElement>("qr-code");

export function showQR(): void {
  const text = area("qr-source").value.trim();
  const squares = text ? makeQR(text, picker("qr-correction").value as Correction) : undefined;
  showMessage("qr-error", text && !squares ? `This is too long for a QR code. The most is about ${qrLimit.toLocaleString()} bytes, less with more error correction.` : "");
  const host = splitURL(text)?.parts.find(([name]) => name === "Host")?.[1].toLowerCase();
  find("qr-local").hidden = !["localhost", "127.0.0.1", "0.0.0.0", "[::1]"].includes(host ?? "");
  canvas.hidden = !squares;
  button("copy-qr").disabled = button("save-qr").disabled = !squares;
  if (squares) draw(squares);
}

function draw(squares: boolean[][]): void {
  const border = 4; // Scanners need this much empty space around it.
  const count = squares.length + border * 2;
  // Whole pixels for each square, so the edges stay sharp.
  const shown = Math.max(2, Math.floor(280 / count));
  const scale = Math.max(shown * 2, 10);
  canvas.width = canvas.height = count * scale;
  canvas.style.width = canvas.style.height = `${count * shown}px`;
  const context = canvas.getContext("2d")!;
  context.fillStyle = "#fff";
  context.fillRect(0, 0, canvas.width, canvas.height);
  context.fillStyle = "#000";
  squares.forEach((row, y) => row.forEach((isDark, x) => isDark && context.fillRect((x + border) * scale, (y + border) * scale, scale, scale)));
}

const image = (): Promise<Blob> => new Promise((resolve, reject) => canvas.toBlob((blob) => (blob ? resolve(blob) : reject(new Error("No image"))), "image/png"));

export function setUpQR(): void {
  find("qr").oninput = showQR;
  setUpCopy(button("copy-qr"), async () => image());
  button("save-qr").onclick = async () => save(new Uint8Array(await (await image()).arrayBuffer()), "QR Code.png");
  showQR();
}
