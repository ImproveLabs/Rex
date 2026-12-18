import { Jobs, type JobsStatusError, type JobsStatusErrorCode } from "./generated/typescript/Jobs.gen";
import { Device, type DeviceModule } from "./generated/typescript/Device.gen";
import type { Status, Priority } from "./generated/typescript/types.gen";

function describe(status: Status): string {
  switch (status.state) {
    case "pending":
      return "pending";
    case "running":
      return status.total === null ? status.bytes.toString() : status.total.toString();
    case "finished":
      return status.output.length.toString();
    default: {
      const exhaustive: never = status;
      return exhaustive;
    }
  }
}

const priority: Priority = "foreground";
Jobs.enqueue({ displayName: "index" });
Jobs.enqueue({ displayName: "index", timeoutMs: undefined }, priority);
Jobs.echoStates([{ state: "running", bytes: 1n }, null]).map(status => status && describe(status));

// @ts-expect-error A u64 is a bigint.
Jobs.status(1);
// @ts-expect-error A tuple payload is flattened beside the tag.
Jobs.echoStates([{ state: "running", progress: { bytes: 1n } }]);

const missing: JobsStatusErrorCode = "ERR_UNKNOWN_JOB";
declare const device: DeviceModule;
void [missing, Device.name, device.available, describe];


function report(error: JobsStatusError): string {
  switch (error.code) {
    case "ERR_UNKNOWN_JOB":
      // @ts-expect-error The other variant's field is absent.
      void error.retryAfterMs;
      return error.jobId.toString();
    case "ERR_QUEUE_BUSY":
      return error.retryAfterMs.toFixed();
    default: {
      const exhaustive: never = error;
      return exhaustive;
    }
  }
}
void report;
