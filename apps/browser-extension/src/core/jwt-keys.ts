import { decodeBase64, encodeBase64 } from "./base64.ts";
import { decode, encode, ToolError } from "./bytes.ts";
import { rewriteJSON } from "./json.ts";

export const jwtAlgorithms = ["HS256", "HS384", "HS512", "RS256", "RS384", "RS512", "PS256", "PS384", "PS512", "ES256", "ES384", "ES512"] as const;
export type JWTAlgorithm = (typeof jwtAlgorithms)[number];
/** A shared secret for HS algorithms, or a PEM key for the others. */
export type JWTKey = { text: string; isBase64: boolean };

export const usesSecret = (algorithm: string): boolean => algorithm.startsWith("HS");
const isKnown = (algorithm: string): algorithm is JWTAlgorithm => (jwtAlgorithms as readonly string[]).includes(algorithm);

/** Checks only the signature, not the dates. Throws when the key can't be used. */
export async function verifyJWT(token: string, algorithm: string, key: JWTKey): Promise<boolean> {
  if (algorithm.toLowerCase() === "none") throw new ToolError("This token is unsigned (alg: none), so anyone could have made it.");
  if (!isKnown(algorithm)) throw new ToolError(`The algorithm “${algorithm}” isn’t supported.`);
  const [header, payload, signature] = token.trim().replace(/^bearer\s+/i, "").split(".");
  const imported = await (usesSecret(algorithm) ? secretKey(key, algorithm) : publicKey(key.text, algorithm));
  return crypto.subtle.verify(parameters(algorithm), imported, decodeBase64(signature!), encode(`${header}.${payload}`));
}

export async function signJWT(payload: string, algorithm: JWTAlgorithm, key: JWTKey, keyID = ""): Promise<string> {
  const body = decode(rewriteJSON(encode(payload), null));
  if (!body.startsWith("{")) throw new ToolError('The payload must be a JSON object, like {"sub": "123"}.');
  const header = JSON.stringify({ alg: algorithm, ...(keyID && { kid: keyID }), typ: "JWT" });
  const unsigned = `${encodeBase64(encode(header), true)}.${encodeBase64(encode(body), true)}`;
  const imported = await (usesSecret(algorithm) ? secretKey(key, algorithm) : privateKey(readPEM(key.text), algorithm));
  try {
    return `${unsigned}.${encodeBase64(new Uint8Array(await crypto.subtle.sign(parameters(algorithm), imported, encode(unsigned))), true)}`;
  } catch {
    throw new ToolError(`Couldn’t sign with this key. It may be too short for ${algorithm}.`);
  }
}

// MARK: Reading keys

const curves: Record<string, string> = { ES256: "P-256", ES384: "P-384", ES512: "P-521" };

function parameters(algorithm: JWTAlgorithm) {
  const bits = Number(algorithm.slice(2));
  const hash = `SHA-${bits}`;
  if (algorithm.startsWith("HS")) return { name: "HMAC", hash };
  if (algorithm.startsWith("RS")) return { name: "RSASSA-PKCS1-v1_5", hash };
  if (algorithm.startsWith("PS")) return { name: "RSA-PSS", hash, saltLength: bits / 8 };
  return { name: "ECDSA", hash, namedCurve: curves[algorithm]! };
}

function secretKey(key: JWTKey, algorithm: JWTAlgorithm): Promise<CryptoKey> {
  if (!key.text) throw new ToolError("Enter the shared secret.");
  // Using a public key as a shared secret is a known way to forge tokens.
  if (key.text.includes("-----BEGIN ")) throw new ToolError(`${algorithm} needs a shared secret, not a PEM key.`);
  const bytes = key.isBase64 ? decodeBase64(key.text) : encode(key.text);
  if (!bytes.length) throw new ToolError("Enter the shared secret.");
  return crypto.subtle.importKey("raw", bytes, parameters(algorithm), false, ["sign", "verify"]);
}

type PEM = { label: string; data: Uint8Array<ArrayBuffer> };

/** The first key or certificate in some PEM text. */
function readPEM(text: string): PEM {
  for (const [, label, body] of text.matchAll(/-----BEGIN ([^-]+)-----([^]*?)-----END \1-----/g)) {
    if (label!.includes("ENCRYPTED") || body!.includes("ENCRYPTED")) throw new ToolError("This key is protected by a passphrase. Use an unencrypted key.");
    // Some EC key files start with a separate parameters block.
    if (!label!.endsWith("KEY") && label !== "CERTIFICATE") continue;
    try {
      return { label: label!, data: decodeBase64(body!) };
    } catch {
      throw new ToolError("The PEM key is damaged.");
    }
  }
  throw new ToolError("Enter a key in PEM format, starting with -----BEGIN.");
}

const wrongKey = (algorithm: JWTAlgorithm, kind: string): ToolError =>
  new ToolError(algorithm.startsWith("ES") ? `${algorithm} needs an EC ${kind}key on the ${curves[algorithm]} curve.` : `${algorithm} needs an RSA ${kind}key.`);

async function publicKey(text: string, algorithm: JWTAlgorithm): Promise<CryptoKey> {
  const pem = readPEM(text);
  const settings = parameters(algorithm);
  try {
    if (pem.label.endsWith("PRIVATE KEY")) {
      // The public key is part of the private one.
      const { kty, n, e, crv, x, y } = await crypto.subtle.exportKey("jwk", await privateKey(pem, algorithm));
      const jwk = kty === "RSA" ? { kty, n, e } : { kty, crv, x, y };
      return await crypto.subtle.importKey("jwk", jwk as JsonWebKey, settings, false, ["verify"]);
    }
    const data = pem.label === "RSA PUBLIC KEY" ? sequence(rsaID, der(0x03, Uint8Array.of(0), pem.data)) : pem.label === "CERTIFICATE" ? certificateKey(pem.data) : pem.data;
    return await crypto.subtle.importKey("spki", data, settings, false, ["verify"]);
  } catch {
    throw wrongKey(algorithm, "");
  }
}

async function privateKey({ label, data }: PEM, algorithm: JWTAlgorithm): Promise<CryptoKey> {
  if (!label.endsWith("PRIVATE KEY")) throw new ToolError("Signing needs a private key.");
  // Web Crypto reads only keys that say what kind they are, so this adds that to the older forms.
  const kind = label === "RSA PRIVATE KEY" ? rsaID : label === "EC PRIVATE KEY" ? curveIDs[curves[algorithm] ?? ""] : undefined;
  try {
    const wrapped = kind ? sequence(Uint8Array.of(0x02, 1, 0), kind, der(0x04, data)) : data;
    return await crypto.subtle.importKey("pkcs8", wrapped, parameters(algorithm), true, ["sign"]);
  } catch {
    throw wrongKey(algorithm, "private ");
  }
}

// MARK: DER, the format inside PEM text

function der(tag: number, ...parts: Uint8Array[]): Uint8Array<ArrayBuffer> {
  const length = parts.reduce((sum, part) => sum + part.length, 0);
  const size = length < 0x80 ? [length] : length < 0x100 ? [0x81, length] : [0x82, length >> 8, length & 0xff];
  const result = new Uint8Array(1 + size.length + length);
  result.set([tag, ...size]);
  let position = 1 + size.length;
  for (const part of parts) {
    result.set(part, position);
    position += part.length;
  }
  return result;
}
const sequence = (...parts: Uint8Array[]): Uint8Array<ArrayBuffer> => der(0x30, ...parts);

const hex = (text: string): Uint8Array<ArrayBuffer> => Uint8Array.from(text.match(/../g)!, (pair) => parseInt(pair, 16));
const rsaID = hex("300d06092a864886f70d0101010500");
const curveIDs: Record<string, Uint8Array> = {
  "P-256": hex("301306072a8648ce3d020106082a8648ce3d030107"),
  "P-384": hex("301006072a8648ce3d020106052b81040022"),
  "P-521": hex("301006072a8648ce3d020106052b81040023"),
};

/** The public key inside a certificate. */
function certificateKey(data: Uint8Array<ArrayBuffer>): Uint8Array<ArrayBuffer> {
  /** Where the value at `start` begins and ends. */
  const read = (start: number): [body: number, end: number] => {
    const first = data[start + 1]!;
    const extra = first & 0x80 ? first & 0x7f : 0;
    let length = extra ? 0 : first;
    for (let index = 0; index < extra; index++) length = length * 256 + data[start + 2 + index]!;
    const body = start + 2 + extra;
    if (!(body + length <= data.length)) throw new ToolError("The certificate is damaged.");
    return [body, body + length];
  };
  let [position] = read(read(0)[0]);
  if (data[position] === 0xa0) position = read(position)[1]; // The version, which old certificates leave out.
  // Then the number, algorithm, issuer, dates and subject.
  for (let field = 0; field < 5; field++) position = read(position)[1];
  return data.slice(position, read(position)[1]);
}
