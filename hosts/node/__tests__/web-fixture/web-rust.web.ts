import { Reader, Writer, rexWebInvoke } from "../../src/web/index.ts";
import type { WebRustModule } from "../../../../crates/rex-web-fixture/generated/typescript/WebRust.gen.ts";
import type { RexInputs } from "../../../../crates/rex-web-fixture/generated/typescript/types.gen.ts";

type Point = RexInputs.Point;
type Axis = RexInputs.Axis;
type Step = RexInputs.Step;

/** Web runtime mirror of `generated/typescript/WebRust.gen.web.ts` for tests (relative imports). */
export const WebRust: WebRustModule = {
  combine(a: number, b: number) {
    const w = new Writer();
    w.writeI32(a);
    w.writeI32(b);
    const bytes = rexWebInvoke("WebRust", "combine", w.toUint8Array());
    const r = new Reader(bytes);
    return r.readI32();
  },
  greet(name: string) {
    const w = new Writer();
    w.writeString(name);
    const bytes = rexWebInvoke("WebRust", "greet", w.toUint8Array());
    const r = new Reader(bytes);
    return r.readString();
  },
  translate(point: Point, dx: number, dy: number) {
    const w = new Writer();
    w.writeRecord(point, () => {
      w.writeI32(point.x);
      w.writeI32(point.y);
    });
    w.writeI32(dx);
    w.writeI32(dy);
    const bytes = rexWebInvoke("WebRust", "translate", w.toUint8Array());
    const r = new Reader(bytes);
    return r.readRecord(() => ({ x: r.readI32(), y: r.readI32() }));
  },
  axisName(axis: Axis) {
    const w = new Writer();
    w.writeString(axis);
    const bytes = rexWebInvoke("WebRust", "axisName", w.toUint8Array());
    const r = new Reader(bytes);
    return r.readString();
  },
  applyStep(value: number, step: Step) {
    const w = new Writer();
    w.writeI32(value);
    if (step.type === "idle") {
      w.writeI32(0);
    } else if (step.type === "by") {
      w.writeI32(1);
      w.writeI32(step.delta);
    } else {
      throw Object.assign(new Error("unknown Step case"), { code: "ERR_REX_ARGUMENT" });
    }
    const bytes = rexWebInvoke("WebRust", "applyStep", w.toUint8Array());
    const r = new Reader(bytes);
    return r.readI32();
  },
};