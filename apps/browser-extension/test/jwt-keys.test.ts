import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { constants, createSign, createVerify, generateKeyPairSync, type KeyObject } from "node:crypto";
import { mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { test } from "node:test";
import { ToolError } from "../src/core/bytes.ts";
import { decodeJWT } from "../src/core/jwt.ts";
import { jwtAlgorithms, signJWT, verifyJWT } from "../src/core/jwt-keys.ts";

const token = "eyJ0eXAiOiJKV1QiLA0KICJhbGciOiJIUzI1NiJ9.eyJpc3MiOiJqb2UiLA0KICJleHAiOjEzMDA4MTkzODAsDQogImh0dHA6Ly9leGFtcGxlLmNvbS9pc19yb290Ijp0cnVlfQ.dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk";
const secret = { text: "AyM1SysPpbyDfgZld3umj1qzKObwVMkoqQ-EstJQLr_T-1qS0gZH75aKtMN3Yj0iPS4hcgUuTwjAzZr1Z9CAow", isBase64: true };
const pem = (text: string) => ({ text, isBase64: false });

test("checks the standard JWT example", async () => {
  assert.equal(await verifyJWT(token, "HS256", secret), true);
  assert.equal(await verifyJWT(token, "HS256", pem("wrong")), false);
});

const rsa = generateKeyPairSync("rsa", { modulusLength: 2048 });
const curve = { ES256: "P-256", ES384: "P-384", ES512: "P-521" } as Record<string, string>;
const privatePEM = (key: KeyObject, type: "pkcs8" | "pkcs1" | "sec1") => key.export({ type: type as "pkcs8", format: "pem" }) as string;
const publicPEM = (key: KeyObject, type: "spki" | "pkcs1") => key.export({ type: type as "spki", format: "pem" }) as string;

test("signs and checks with every algorithm and kind of key", async () => {
  for (const algorithm of jwtAlgorithms) {
    if (algorithm.startsWith("HS")) {
      const signed = await signJWT('{ "sub": "1" }', algorithm, pem("key"), "my key");
      assert.equal(decodeJWT(signed).header, `{\n  "alg": "${algorithm}",\n  "kid": "my key",\n  "typ": "JWT"\n}`);
      assert.equal(await verifyJWT(signed, algorithm, pem("key")), true);
      continue;
    }
    const isEC = algorithm.startsWith("ES");
    const { privateKey, publicKey } = isEC ? generateKeyPairSync("ec", { namedCurve: curve[algorithm]! }) : rsa;
    const privates = [privatePEM(privateKey, "pkcs8"), privatePEM(privateKey, isEC ? "sec1" : "pkcs1")];
    const publics = [publicPEM(publicKey, "spki"), ...(isEC ? [] : [publicPEM(publicKey, "pkcs1")]), ...privates];
    for (const key of privates) {
      const signed = await signJWT('{"sub":"1"}', algorithm, pem(key));
      const [header, payload, signature] = signed.split(".");
      const hash = `SHA${algorithm.slice(2)}`;
      const settings = isEC ? { dsaEncoding: "ieee-p1363" as const } : algorithm.startsWith("PS") ? { padding: constants.RSA_PKCS1_PSS_PADDING } : {};
      assert.ok(createVerify(hash).update(`${header}.${payload}`).verify({ key: publicKey, ...settings }, signature!, "base64url"), `Node.js accepts ${algorithm}`);
      const other = `${header}.${payload}.${createSign(hash).update(`${header}.${payload}`).sign({ key: privateKey, ...settings, ...(algorithm.startsWith("PS") && { saltLength: 32 * (Number(algorithm.slice(2)) / 256) }) }, "base64url")}`;
      for (const reader of publics) {
        assert.equal(await verifyJWT(signed, algorithm, pem(reader)), true, algorithm);
        assert.equal(await verifyJWT(other, algorithm, pem(reader)), true, `${algorithm} from Node.js`);
        assert.equal(await verifyJWT(`${header}.e30.${signature}`, algorithm, pem(reader)), false);
      }
    }
  }
});

test("reads the key in a certificate", async () => {
  const folder = mkdtempSync(join(tmpdir(), "jwt-"));
  try {
    for (const [algorithm, keys] of [["RS256", rsa], ["ES256", generateKeyPairSync("ec", { namedCurve: "P-256" })]] as const) {
      const key = privatePEM(keys.privateKey, "pkcs8");
      writeFileSync(join(folder, "key.pem"), key);
      const certificate = execFileSync("openssl", ["req", "-x509", "-new", "-key", join(folder, "key.pem"), "-subj", "/CN=test", "-days", "1"], { encoding: "utf8", stdio: ["ignore", "pipe", "ignore"] });
      assert.equal(await verifyJWT(await signJWT("{}", algorithm, pem(key)), algorithm, pem(certificate)), true);
    }
  } finally {
    rmSync(folder, { recursive: true });
  }
});

test("explains keys that can't be used", async () => {
  const ec = generateKeyPairSync("ec", { namedCurve: "P-256" });
  const publicText = publicPEM(rsa.publicKey, "spki");
  const cases: [() => Promise<unknown>, RegExp][] = [
    [() => verifyJWT(token, "HS256", pem(publicText)), /shared secret, not a PEM/],
    [() => verifyJWT(token, "none", pem("x")), /unsigned/],
    [() => verifyJWT(token, "XX1", pem("x")), /“XX1” isn’t supported/],
    [() => verifyJWT(token, "RS256", pem("x")), /PEM format/],
    [() => verifyJWT(token, "ES256", pem(publicText)), /EC key on the P-256/],
    [() => verifyJWT(token, "RS256", pem(publicPEM(ec.publicKey, "spki"))), /RSA key/],
    [() => signJWT("{}", "RS256", pem(publicText)), /needs a private key/],
    [() => signJWT("{}", "ES384", pem(privatePEM(ec.privateKey, "sec1"))), /P-384/],
    [() => signJWT("[]", "HS256", pem("x")), /JSON object/],
    [() => signJWT("{", "HS256", pem("x")), /Invalid JSON/],
    [() => signJWT("{}", "HS256", pem("")), /shared secret/],
  ];
  for (const [run, message] of cases) await assert.rejects(run, (error) => error instanceof ToolError && message.test(error.message), String(message));
});
