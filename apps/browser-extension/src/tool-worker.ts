// Runs the slower tools away from the page, so it never freezes and the work can be stopped.
import { ToolError } from "./core/bytes.ts";
import { jobs, type JobRequest, type JobResponse } from "./core/jobs.ts";

const worker = self as unknown as { onmessage: (event: MessageEvent<JobRequest>) => void; postMessage(message: JobResponse): void };

worker.onmessage = async ({ data }) => {
  try {
    worker.postMessage({ output: await (jobs[data.kind] as (input: unknown) => unknown)(data.input) });
  } catch (error) {
    worker.postMessage({ error: error instanceof ToolError ? error.message : "This is too large to work on here." });
  }
};
