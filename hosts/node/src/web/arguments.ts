// Handle conversion runs before wasm can validate the original JavaScript value.
function plainObject(value: unknown): boolean {
  if (typeof value !== "object" || value === null || Array.isArray(value)) return false;
  const prototype = Object.getPrototypeOf(value);
  return prototype === Object.prototype || prototype === null;
}

function argument<T>(expected: string, convert: () => T): T {
  try {
    return convert();
  } catch (cause) {
    // Property access and enumeration can also throw on getters and proxies.
    throw Object.assign(new Error(`Expected ${expected}`, { cause }), { code: "ERR_REX_ARGUMENT" });
  }
}

export const rexWebEncode = {
  map<T>(value: Record<string, T>, encode: (item: T) => unknown): Record<string, unknown> {
    return argument("a plain dictionary", () => {
      if (!plainObject(value)) throw new TypeError("Invalid dictionary");
      return Object.fromEntries(Object.entries(value).map(([key, item]) => [key, encode(item)]));
    });
  },
};
