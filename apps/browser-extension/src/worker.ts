// Formats away from the page, so the page never freezes.
import { ToolError } from "./core/bytes.ts";
import { format } from "./core/format.ts";
import type { FormatRequest, FormatResponse } from "./messages.ts";

const worker = self as unknown as { onmessage: (event: MessageEvent<FormatRequest>) => void; postMessage(message: FormatResponse, transfer?: Transferable[]): void };

worker.onmessage = ({ data }) => {
  try {
    const bytes = format(data.bytes, data.language, data.indent);
    worker.postMessage({ bytes }, [bytes.buffer]);
  } catch (error) {
    const isMistake = error instanceof ToolError;
    worker.postMessage({ error: isMistake ? error.message : "There isn’t enough memory for this document.", offset: isMistake ? error.offset : undefined });
  }
};
