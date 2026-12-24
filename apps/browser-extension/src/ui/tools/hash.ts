import { encode } from "../../core/bytes.ts";
import { checksumLine, expectedChecksum, hashAlgorithms, matchingAlgorithm, type Hashes } from "../../core/hash.ts";
import { area, button, find, input, messageOf, showMessage, showRows } from "../dom.ts";
import { Job } from "../jobs.ts";

const job = new Job("hash");
/** The whole file has to fit in memory, because browsers can't hash it in pieces. */
const sizeLimit = 1_000_000_000;
let file: File | undefined;
let hashes: Hashes | undefined;

export const getHashFile = (): File | undefined => file;

export function setHashFile(chosen: File | undefined): void {
  file = chosen;
  find("hash-title").textContent = file ? "File" : "Text";
  showMessage("hash-file-name", file?.name);
  area("hash-source").hidden = file !== undefined;
  button("hash-use-text").hidden = !file;
}

export async function showHash(): Promise<void> {
  const usesKey = input("hash-uses-key").checked;
  input("hash-key").hidden = !usesKey;
  showMessage("hash-error");
  try {
    if (file && file.size > sizeLimit) {
      job.stop();
      showMessage("hash-error", "This file is too large to hash here. The limit is 1 GB. The Mac app can hash larger files.");
      hashes = undefined;
    } else {
      if (file) hashes = undefined; // Doesn't show another file's results while it works.
      showResults(file ? "Working…" : "");
      const result = await job.run({ data: file ?? new Blob([area("hash-source").value]), key: usesKey ? encode(input("hash-key").value) : undefined });
      if (!result) return;
      hashes = result;
    }
  } catch (error) {
    hashes = undefined;
    showMessage("hash-error", file ? "This file couldn’t be read. It may have changed or be too large." : messageOf(error));
  }
  showResults();
}

function showResults(waiting = ""): void {
  const isUppercase = input("hash-uppercase").checked;
  const prefix = input("hash-uses-key").checked ? "HMAC-" : "";
  const shown = hashes;
  if (shown) showRows("hash-rows", hashAlgorithms.map((algorithm) => [prefix + algorithm, isUppercase ? shown[algorithm].toUpperCase() : shown[algorithm]]));
  else showRows("hash-rows", waiting ? [["", waiting]] : [], false);

  const text = area("hash-expected").value;
  // A list of checksums for many files: take the line that names this one.
  const expected = expectedChecksum((file && checksumLine(file.name, text)) ?? text);
  const algorithm = expected && shown && matchingAlgorithm(expected, shown);
  const note = find("hash-match");
  note.className = algorithm ? "good" : "bad";
  if (!text.trim() || !shown) note.textContent = "";
  else if (!expected) note.textContent = "That isn’t an MD5, SHA-1 or SHA-2 checksum.";
  else if (algorithm) note.textContent = `✓ Matches the ${prefix}${algorithm} checksum.`;
  else note.textContent = `✗ Doesn’t match. The ${file ? "file" : "text"} is different from what was expected.`;
  [...find("hash-rows").querySelectorAll("dt")].forEach((label, index) => label.classList.toggle("matching", algorithm === hashAlgorithms[index]));
}

export function setUpHash(): void {
  const open = (chosen: File | undefined) => {
    setHashFile(chosen);
    void showHash();
  };
  find("hash").oninput = (event) => {
    const { id } = event.target as HTMLElement;
    if (id === "hash-file") return;
    if (id === "hash-expected" || id === "hash-uppercase") showResults();
    else void showHash();
  };
  const chooser = input("hash-file");
  button("hash-open").onclick = () => chooser.click();
  chooser.onchange = () => {
    if (chooser.files?.[0]) open(chooser.files[0]);
    chooser.value = "";
  };
  button("hash-use-text").onclick = () => open(undefined);
  find("hash").ondrop = (event) => {
    const dropped = event.dataTransfer?.files[0];
    if (!dropped) return;
    event.preventDefault();
    event.stopPropagation(); // Other tools send files to the formatter.
    open(dropped);
  };
  void showHash();
}
