import { decodeURL, encodeURL, splitURL, type URLMode } from "../../core/url.ts";
import { area, button, find, input, messageOf, picker, setUpCopy, showMessage, showRows } from "../dom.ts";

export function showURL(): void {
  const text = area("url-source").value;
  const mode = picker("url-mode").value as URLMode;
  const isDecoding = input("url-decode").checked;
  let result = "";
  let message = "";
  try {
    result = isDecoding ? decodeURL(text, mode) : encodeURL(text, mode);
  } catch (error) {
    message = messageOf(error);
  }
  area("url-result").value = result;
  showMessage("url-error", message);
  button("copy-url").disabled = button("url-swap").disabled = !result;
  // The input if it's a URL, since decoding first can turn an encoded & into a real one.
  // Otherwise the decoded result, such as a URL that was encoded as one value.
  const parts = text.length > 64_000 ? undefined : (splitURL(text) ?? (isDecoding ? splitURL(result) : undefined));
  find("url-parts").hidden = !parts;
  find("url-query").hidden = !parts?.query.length;
  showRows("url-part-rows", parts?.parts ?? []);
  showRows("url-query-rows", (parts?.query ?? []).map(([name, value]) => [name, value ?? "(no value)"]));
}

export function setUpURL(): void {
  find("url").oninput = showURL;
  setUpCopy(button("copy-url"), () => area("url-result").value || undefined);
  button("url-swap").onclick = () => {
    area("url-source").value = area("url-result").value;
    input(input("url-decode").checked ? "url-encode" : "url-decode").checked = true;
    showURL();
  };
  showURL();
}
