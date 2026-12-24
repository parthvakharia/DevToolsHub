// Sends a zip to the Chrome Web Store as a new version, and submits it for review.
// The extension must already be in the store, because its first version has to be uploaded by hand.
//   node scripts/publish-chrome.mjs DevToolsHub-Chrome-0.2.0.zip
import { createSign } from "node:crypto";
import { readFile } from "node:fs/promises";

const { CHROME_SERVICE_ACCOUNT, CHROME_PUBLISHER_ID, CHROME_EXTENSION_ID } = process.env;
const api = process.env.CHROME_API ?? "https://chromewebstore.googleapis.com"; // Replaced in tests.
const file = process.argv[2];

function fail(message) {
  console.error(message);
  process.exit(1);
}
if (!file) fail("Give the zip to publish.");
if (!CHROME_SERVICE_ACCOUNT || !CHROME_PUBLISHER_ID || !CHROME_EXTENSION_ID) {
  fail("Set CHROME_SERVICE_ACCOUNT, CHROME_PUBLISHER_ID and CHROME_EXTENSION_ID. The README explains where they come from.");
}

async function send(url, options) {
  const response = await fetch(url, options);
  const text = await response.text();
  if (!response.ok) fail(`The request failed (${response.status}): ${text}`);
  return JSON.parse(text);
}

async function getToken() {
  const { client_email, private_key, token_uri } = JSON.parse(CHROME_SERVICE_ACCOUNT);
  const now = Math.floor(Date.now() / 1000);
  const encode = (value) => Buffer.from(JSON.stringify(value)).toString("base64url");
  const claims = { iss: client_email, scope: "https://www.googleapis.com/auth/chromewebstore", aud: token_uri, iat: now, exp: now + 3600 };
  const content = `${encode({ alg: "RS256", typ: "JWT" })}.${encode(claims)}`;
  const assertion = `${content}.${createSign("RSA-SHA256").update(content).sign(private_key, "base64url")}`;
  const body = new URLSearchParams({ grant_type: "urn:ietf:params:oauth:grant-type:jwt-bearer", assertion });
  return (await send(token_uri, { method: "POST", body })).access_token;
}

const item = `publishers/${CHROME_PUBLISHER_ID}/items/${CHROME_EXTENSION_ID}`;
const zip = await readFile(file);
const headers = { Authorization: `Bearer ${await getToken()}` };

let { uploadState: state } = await send(`${api}/upload/v2/${item}:upload`, { method: "POST", headers, body: zip });
for (let tries = 0; state === "IN_PROGRESS" && tries < 60; tries++) {
  await new Promise((resolve) => setTimeout(resolve, 5000));
  state = (await send(`${api}/v2/${item}:fetchStatus`, { headers })).lastAsyncUploadState;
}
if (state !== "SUCCEEDED") fail(`The upload didn't finish: ${state}. The Developer Dashboard may say why.`);

const { state: result, warningInfo } = await send(`${api}/v2/${item}:publish`, { method: "POST", headers });
if (warningInfo) console.log("Warnings:", JSON.stringify(warningInfo, null, 2));
if (!["PENDING_REVIEW", "STAGED", "PUBLISHED", "PUBLISHED_TO_TESTERS"].includes(result)) fail(`It wasn't submitted: ${result}`);
console.log(`Submitted to the Chrome Web Store: ${result}`);
