import { Downloads } from "./generated/typescript/Downloads.gen";

export async function run(signal: AbortSignal): Promise<bigint> {
  using download = Downloads.start("https://example.test", bytes => bytes.toString());
  Downloads.observe({ started() {}, stopped() {} });
  Downloads.cancel(download);
  const group = Downloads.group([download]);
  const state = Downloads.active(group.items[0]);
  if (state.type === "running") state.handle.cancel();
  // @ts-expect-error The getter is readonly.
  download.received = 1n;
  // @ts-expect-error The opaque object cannot be a number.
  Downloads.cancel(42);
  // @ts-expect-error A multi-method listener must provide both methods.
  Downloads.observe({ started() {} });
  await Downloads.size("https://example.test", { signal });
  return await download.finished({ signal });
}
