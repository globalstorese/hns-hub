// Text saved by the game servers before they told the database they send UTF-8:
// "pÃ¥" was "på". Turn such text back; anything else is returned as it is.
const MOJIBAKE = /[Â-ô][\u0080-¿]/;
export function fixText(value) {
  if (value == null) return value;
  const s = String(value);
  if (!MOJIBAKE.test(s)) return s;
  const codes = Array.from(s, (c) => c.codePointAt(0));
  if (codes.some((c) => c > 255)) return s;
  try {
    return new TextDecoder('utf-8', { fatal: true }).decode(Uint8Array.from(codes));
  } catch {
    return s;
  }
}
