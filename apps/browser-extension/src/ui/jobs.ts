import { ToolError } from "../core/bytes.ts";
import type { JobRequest, JobResponse, Jobs } from "../core/jobs.ts";

type Input<Kind extends keyof Jobs> = Parameters<Jobs[Kind]>[0];
type Output<Kind extends keyof Jobs> = Awaited<ReturnType<Jobs[Kind]>>;

/** Runs one kind of work in a worker. Newer work replaces older work that hasn't finished. */
export class Job<Kind extends keyof Jobs> {
  readonly #kind: Kind;
  #worker: Worker | undefined;
  #stop: (() => void) | undefined;

  constructor(kind: Kind) {
    this.#kind = kind;
  }

  /** Stops the work, if there is any. */
  stop(): void {
    this.#stop?.();
  }

  /** Returns undefined if the work was stopped. After `timeLimit` milliseconds, it fails with `timeMessage`. */
  run(input: Input<Kind>, timeLimit = 0, timeMessage = ""): Promise<Output<Kind> | undefined> {
    this.stop();
    const worker = (this.#worker ??= new Worker("tool-worker.js", { type: "module" }));
    return new Promise((resolve, reject) => {
      const end = () => {
        clearTimeout(timer);
        this.#stop = undefined;
      };
      const quit = () => {
        end();
        worker.terminate();
        this.#worker = undefined;
      };
      const fail = (message: string) => {
        quit();
        reject(new ToolError(message));
      };
      const timer = timeLimit ? setTimeout(() => fail(timeMessage), timeLimit) : undefined;
      this.#stop = () => {
        quit();
        resolve(undefined);
      };
      worker.onmessage = ({ data }: MessageEvent<JobResponse>) => {
        end();
        if ("error" in data) reject(new ToolError(data.error));
        else resolve(data.output as Output<Kind>);
      };
      worker.onerror = () => fail("This is too large to work on here.");
      worker.postMessage({ kind: this.#kind, input } as JobRequest);
    });
  }
}
