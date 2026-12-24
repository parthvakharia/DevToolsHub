/** A whole number from 0 up to, but not including, `limit`. Every number is equally likely. */
export function randomBelow(limit: number): number {
  const values = new Uint32Array(1);
  const end = 2 ** 32 - (2 ** 32 % limit);
  do crypto.getRandomValues(values);
  while (values[0]! >= end);
  return values[0]! % limit;
}

export function shuffled<Item>(items: readonly Item[]): Item[] {
  const result = [...items];
  for (let index = result.length - 1; index > 0; index--) {
    const other = randomBelow(index + 1);
    [result[index], result[other]] = [result[other]!, result[index]!];
  }
  return result;
}

// MARK: UUID

export const uuidLimit = 1000;
export type UUIDOptions = { version: 4 | 7; count: number; uppercase: boolean; hyphens: boolean };

export function makeUUIDs({ version, count, uppercase, hyphens }: UUIDOptions, now = Date.now()): string[] {
  const total = Math.min(Math.max(Math.trunc(count) || 1, 1), uuidLimit);
  // v7 leaves 12 bits after the timestamp. Counting up in them keeps a batch in order.
  const firstCounter = randomBelow(0x1000 - uuidLimit);
  return Array.from({ length: total }, (_, index) => {
    let text: string = version === 4 ? crypto.randomUUID() : uuid7(now, firstCounter + index);
    if (!hyphens) text = text.replaceAll("-", "");
    return uppercase ? text.toUpperCase() : text;
  });
}

/** Layout from RFC 9562: 48-bit milliseconds, version, counter, variant, random. */
function uuid7(milliseconds: number, counter: number): string {
  const time = Math.max(0, milliseconds).toString(16).padStart(12, "0");
  const random = crypto.randomUUID().slice(19); // Has the right variant already.
  return `${time.slice(0, 8)}-${time.slice(8)}-7${counter.toString(16).padStart(3, "0")}-${random}`;
}

// MARK: Password

export const passwordLengths = { min: 4, max: 128 };
export type PasswordOptions = { length: number; lowercase: boolean; uppercase: boolean; digits: boolean; symbols: boolean; avoidsLookalikes: boolean };

function characterSets(options: PasswordOptions): string[] {
  const sets: string[] = [];
  if (options.lowercase) sets.push("abcdefghijklmnopqrstuvwxyz");
  if (options.uppercase) sets.push("ABCDEFGHIJKLMNOPQRSTUVWXYZ");
  if (options.digits) sets.push("0123456789");
  if (options.symbols) sets.push("!@#$%^&*()-_=+[]{};:,.?/|");
  return options.avoidsLookalikes ? sets.map((set) => set.replace(/[O0oIl1|]/g, "")) : sets;
}

const safeLength = (length: number): number => Math.min(Math.max(Math.trunc(length) || 0, passwordLengths.min), passwordLengths.max);

/** Returns undefined when no kind of character is turned on. */
export function makePassword(options: PasswordOptions): string | undefined {
  const sets = characterSets(options);
  const alphabet = sets.join("");
  if (!alphabet) return undefined;
  // Retry until every chosen kind appears. Forcing one of each in would make some passwords
  // likelier than others.
  for (;;) {
    let password = "";
    for (let index = 0; index < safeLength(options.length); index++) password += alphabet[randomBelow(alphabet.length)];
    if (sets.every((set) => [...password].some((character) => set.includes(character)))) return password;
  }
}

/** Bits of randomness: log2 of how many different passwords these options can produce. */
export function passwordEntropy(options: PasswordOptions): number {
  const sizes = characterSets(options).map((set) => set.length);
  const total = sizes.reduce((sum, size) => sum + size, 0);
  if (!total) return 0;
  // Count passwords containing every kind by adding and subtracting those missing some.
  let possible = 0;
  for (let mask = 0; mask < 1 << sizes.length; mask++) {
    const missing = sizes.filter((_, index) => (mask >> index) & 1);
    const remaining = total - missing.reduce((sum, size) => sum + size, 0);
    possible += (missing.length % 2 ? -1 : 1) * remaining ** safeLength(options.length);
  }
  return Math.log2(possible);
}

export function passwordStrength(entropy: number): "Weak" | "Fair" | "Strong" | "Very strong" {
  return entropy < 50 ? "Weak" : entropy < 75 ? "Fair" : entropy < 110 ? "Strong" : "Very strong";
}
