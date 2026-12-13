globalThis.structuredClone = value => JSON.parse(JSON.stringify(value));
globalThis.TextEncoder = class {
    encode(value) { return new Uint8Array(toUTF8(String(value))); }
};
globalThis.URL = class {
    constructor(target, base = "") {
        Object.assign(this, resolveURL(String(target), String(base)));
        if (!this.href) throw Error("Invalid URL");
    }
    toString() { return this.href; }
};
